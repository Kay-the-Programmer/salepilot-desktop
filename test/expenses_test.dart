import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/models/expense.dart';
import 'package:salepilot_desktop/data/repositories/expenses_repository.dart';
import 'package:salepilot_desktop/data/repositories/products_repository.dart';
import 'package:salepilot_desktop/data/repositories/sales_repository.dart';
import 'package:salepilot_desktop/data/sync/sync_engine.dart';

/// Recording an expense at the till. Same offline guarantees as a sale: it is
/// saved locally first, queued, and never parked — the money already left the
/// drawer, so losing the record is not an option.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() async => db.close());

  const transport = ExpenseAccount(id: 'acc-exp-1', name: 'Transport', number: '6100');
  const pettyCash = ExpenseAccount(id: 'acc-cash-1', name: 'Petty Cash', number: '1010');

  ExpensesRepository repoFor(String base) => ExpensesRepository(
        api: ApiClient(baseUrl: base, tokenProvider: () async => 't'),
        db: db,
      );

  SyncEngine engineFor(String base) {
    final api = ApiClient(baseUrl: base, tokenProvider: () async => 't');
    final products = ProductsRepository(api: api, db: db);
    return SyncEngine(
      db: db,
      sales: SalesRepository(api: api, db: db, products: products),
      recoverOnStart: false,
    );
  }

  /// Records every request and answers with [respond].
  Future<(String, List<Map<String, dynamic>>)> serve(
    (int, Object?) Function(String method, String path) respond,
  ) async {
    final hits = <Map<String, dynamic>>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      hits.add({
        'method': req.method,
        'path': req.uri.path,
        'idempotencyKey': req.headers.value('x-idempotency-key'),
        if (raw.isNotEmpty) ...Map<String, dynamic>.from(jsonDecode(raw) as Map),
      });
      final (status, payload) = respond(req.method, req.uri.path);
      req.response.statusCode = status;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(payload ?? {}));
      await req.response.close();
    });
    return ('http://${server.address.host}:${server.port}/api', hits);
  }

  test('an expense recorded offline is kept and queued', () async {
    final repo = repoFor('http://127.0.0.1:1/api'); // nothing listening
    final id = await repo.recordExpense(
      description: 'Taxi to supplier',
      amount: 45.5,
      expenseAccount: transport,
      paymentAccount: pettyCash,
      reference: 'RC-1',
    );

    final rows = await repo.watchRecent().first;
    expect(rows.single.id, id);
    expect(rows.single.amount, 45.5);
    expect(rows.single.synced, 0);

    final queued = (await db.dueSyncEntries(now: 1 << 62)).single;
    expect(queued.endpoint, '/expenses');
    expect(queued.method, 'POST');
    expect(queued.refKey, 'expense:$id');
    expect(queued.idempotencyKey, id,
        reason: 'a replay must dedupe server-side, not record the spend twice');
  });

  test('the queued expense is pushed with the fields the API requires',
      () async {
    final (base, hits) = await serve((m, p) => (201, {'id': 'exp-server-1'}));
    final repo = repoFor(base);
    await repo.recordExpense(
      description: 'Airtime',
      amount: 20,
      expenseAccount: transport,
      paymentAccount: pettyCash,
      category: 'Transport',
      date: DateTime(2026, 8, 9),
    );

    final engine = engineFor(base);
    addTearDown(engine.dispose);
    await engine.drain();

    final post = hits.singleWhere((h) => h['method'] == 'POST');
    expect(post['path'], '/api/expenses');
    expect(post['date'], '2026-08-09');
    expect(post['amount'], 20);
    expect(post['expenseAccountId'], transport.id);
    expect(post['paymentAccountId'], pettyCash.id);
    expect(post['idempotencyKey'], isNotNull);
    expect(await db.pendingSyncCount(), 0);

    final rows = await repo.watchRecent().first;
    expect(rows.single.synced, 1, reason: 'the local row is marked as landed');
  });

  test('a rejected expense stays queued rather than being parked', () async {
    // Money movements are never dead-lettered — a 400 must not make the record
    // disappear from the queue.
    final (base, _) = await serve((m, p) => (400, {'message': 'Missing fields'}));
    final repo = repoFor(base);
    await repo.recordExpense(
      description: 'Rejected',
      amount: 5,
      expenseAccount: transport,
      paymentAccount: pettyCash,
    );

    final engine = engineFor(base);
    addTearDown(engine.dispose);
    await engine.drain();

    expect(await db.deadLetterCount(), 0);
    expect(await db.pendingSyncCount(), 1);
  });

  test('account options are cached so an offline till can still record',
      () async {
    final (base, _) = await serve((m, p) => (
          200,
          {
            'expenseAccounts': [
              {'id': 'acc-exp-1', 'name': 'Transport', 'number': '6100'}
            ],
            'paymentAccounts': [
              {'id': 'acc-cash-1', 'name': 'Petty Cash', 'number': '1010'}
            ],
          }
        ));
    final online = await repoFor(base).loadAccounts();
    expect(online.expenseAccounts.single.label, '6100 · Transport');

    // Same database, unreachable server: the cached options are still served.
    final offline = await repoFor('http://127.0.0.1:1/api').loadAccounts();
    expect(offline.expenseAccounts.single.id, 'acc-exp-1');
    expect(offline.paymentAccounts.single.name, 'Petty Cash');
    expect(offline.isEmpty, isFalse);
  });

  test('a till with no accounts configured reports empty, not broken',
      () async {
    final (base, _) = await serve((m, p) => (403, {'message': 'Forbidden'}));
    final accounts = await repoFor(base).loadAccounts();
    expect(accounts.isEmpty, isTrue);
  });

  test('the day total covers what this till recorded today', () async {
    final repo = repoFor('http://127.0.0.1:1/api');
    await repo.recordExpense(
        description: 'A', amount: 10, expenseAccount: transport, paymentAccount: pettyCash);
    await repo.recordExpense(
        description: 'B', amount: 15.25, expenseAccount: transport, paymentAccount: pettyCash);
    expect(await repo.recordedToday(), 25.25);
  });

  test('an approved expense carries the approval', () async {
    final repo = repoFor('http://127.0.0.1:1/api');
    await repo.recordExpense(
      description: 'Generator',
      amount: 900,
      expenseAccount: transport,
      paymentAccount: pettyCash,
      overrideId: 'OVR-9',
    );
    final entry = (await db.dueSyncEntries(now: 1 << 62)).single;
    expect(entry.toString(), contains('OVR-9'));
  });

}
