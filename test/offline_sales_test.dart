import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/models/user.dart';
import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/repositories/products_repository.dart';
import 'package:salepilot_desktop/data/repositories/sales_repository.dart';
import 'package:salepilot_desktop/data/sync/sync_engine.dart';

/// Durability rules for offline trading. The promise these tests defend: a sale
/// the cashier completed is never lost, never silently parked, and never
/// double-recorded — no matter how long the till is offline.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() async => db.close());

  /// Points at a closed port: every request fails at the transport layer,
  /// exactly like trading with no connectivity.
  SalesRepository offlineRepo() {
    final api = ApiClient(
        baseUrl: 'http://127.0.0.1:1/api', tokenProvider: () async => 't');
    return SalesRepository(
      api: api,
      db: db,
      products: ProductsRepository(api: api, db: db),
    );
  }

  Future<Sale> ringUpSale(SalesRepository repo, {double total = 25}) {
    return repo.finalizeSale(repo.buildSale(
      cart: [
        CartItem(
            productId: 'p1',
            name: 'Cola',
            sku: 'COLA',
            price: total,
            quantity: 1,
            stock: 10),
      ],
      subtotal: total,
      tax: 0,
      discount: 0,
      total: total,
      amountPaid: total,
      paymentStatus: 'paid',
    ));
  }

  test('a full day offline never parks a sale', () async {
    final repo = offlineRepo();
    final sale = await ringUpSale(repo);
    final engine = SyncEngine(db: db, sales: repo, recoverOnStart: false);
    addTearDown(engine.dispose);

    // More attempts than the 10-try budget that used to park an entry.
    for (var i = 0; i < 13; i++) {
      final entry = (await db.dueSyncEntries(now: 1 << 62)).single;
      await repo.pushQueueEntry(entry);
    }

    expect(await db.deadLetterCount(), 0,
        reason: 'transport failure must never consume the retry budget');
    expect(await db.pendingSyncCount(), 1);
    final rows = await db.unsyncedSales();
    expect(rows.single.transactionId, sale.transactionId);
    expect(jsonDecode(rows.single.payloadJson)['total'], 25);
    // Each unreachable-host attempt costs a connect timeout.
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a server rejection keeps the sale queued rather than parking it',
      () async {
    // 400 is "permanent" for ordinary data — for a completed sale it must not
    // be, or the takings vanish from the queue with no way back.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      req.response.statusCode = 400;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'message': 'Store context required'}));
      await req.response.close();
    });

    final api = ApiClient(
        baseUrl: 'http://${server.address.host}:${server.port}/api',
        tokenProvider: () async => 't');
    final repo = SalesRepository(
        api: api, db: db, products: ProductsRepository(api: api, db: db));
    await ringUpSale(repo);

    final entry = (await db.dueSyncEntries(now: 1 << 62)).single;
    final result = await repo.pushQueueEntry(entry);

    expect(result, PushResult.retryLater);
    expect(await db.deadLetterCount(), 0);
    expect(await db.pendingSyncCount(), 1);
  });

  test('a sale the server keeps refusing is set aside, and tried again at startup',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      await req.drain<void>();
      req.response
        ..statusCode = 422
        ..headers.contentType = ContentType.json
        ..write('{"message":"A line is wrong"}');
      await req.response.close();
    });
    final api = ApiClient(
        baseUrl: 'http://127.0.0.1:${server.port}/api',
        tokenProvider: () async => 't');
    final repo = SalesRepository(
        api: api, db: db, products: ProductsRepository(api: api, db: db));
    await ringUpSale(repo);

    var last = PushResult.retryLater;
    for (var i = 0; i < 12 && last == PushResult.retryLater; i++) {
      final entry = (await db.dueSyncEntries(now: 1 << 62)).single;
      last = await repo.pushQueueEntry(entry);
    }
    expect(last, PushResult.deadLettered);
    expect(await db.deadLetterCount(), 1);
    expect(await db.unsyncedSales(), hasLength(1), reason: 'never dropped');

    await repo.recoverUnsyncedSales();
    expect(await db.deadLetterCount(), 0);
    expect(await db.dueSyncEntries(now: 1 << 62), hasLength(1));
  });

  test('a sale whose queue entry was lost is rebuilt at startup', () async {
    final repo = offlineRepo();
    final sale = await ringUpSale(repo);
    // Simulate the entry disappearing (crash mid-drain, an old build parking it,
    // a wiped queue). The sale row is all we have left.
    for (final e in await db.dueSyncEntries(now: 1 << 62)) {
      await db.deleteSyncEntry(e.id);
    }
    expect(await db.pendingSyncCount(), 0);

    final recovered = await repo.recoverUnsyncedSales();

    expect(recovered, 1);
    final entry = (await db.dueSyncEntries(now: 1 << 62)).single;
    expect(entry.endpoint, '/sales');
    expect(entry.refKey, sale.transactionId);
    expect(entry.idempotencyKey, sale.transactionId,
        reason: 'replays must dedupe server-side, not double-record');
  });

  test('recovery un-parks sales stranded by an earlier build', () async {
    final repo = offlineRepo();
    await ringUpSale(repo);
    final entry = (await db.dueSyncEntries(now: 1 << 62)).single;
    await db.markDeadLetter(entry.id, 'Gave up after 10 attempts: timeout');
    expect(await db.deadLetterCount(), 1);

    await repo.recoverUnsyncedSales();

    expect(await db.deadLetterCount(), 0);
    expect(await db.pendingSyncCount(), 1, reason: 'revived, not duplicated');
  });

  test('recovery is idempotent — no duplicate queue entries', () async {
    final repo = offlineRepo();
    await ringUpSale(repo);
    await repo.recoverUnsyncedSales();
    await repo.recoverUnsyncedSales();
    expect(await db.pendingSyncCount(), 1);
  });

  test('a synced sale is not resurrected', () async {
    final repo = offlineRepo();
    final sale = await ringUpSale(repo);
    for (final e in await db.dueSyncEntries(now: 1 << 62)) {
      await db.deleteSyncEntry(e.id);
    }
    await db.markSaleSynced(sale.transactionId);

    expect(await repo.recoverUnsyncedSales(), 0);
    expect(await db.pendingSyncCount(), 0);
  });

  test('one rejected sale does not hold up the sales behind it', () async {
    final rejected = <String>{};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      final txn = jsonDecode(raw)['transactionId'] as String;
      // The first sale is always rejected; everything else succeeds.
      final bad = rejected.isEmpty || rejected.contains(txn);
      rejected.add(txn);
      req.response.statusCode = bad ? 400 : 201;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'transactionId': txn}));
      await req.response.close();
    });

    final api = ApiClient(
        baseUrl: 'http://${server.address.host}:${server.port}/api',
        tokenProvider: () async => 't');
    final repo = SalesRepository(
        api: api, db: db, products: ProductsRepository(api: api, db: db));
    await ringUpSale(repo, total: 10);
    await ringUpSale(repo, total: 20);
    await ringUpSale(repo, total: 30);

    final engine = SyncEngine(db: db, sales: repo, recoverOnStart: false);
    addTearDown(engine.dispose);
    await engine.drain();

    expect(await db.pendingSyncCount(), 1,
        reason: 'only the rejected sale should remain queued');
    final left = await db.unsyncedSales();
    expect(left.single.total, 10);
  });

  test('the local database is crash-durable (WAL + full sync)', () async {
    final dir = await Directory.systemTemp.createTemp('sp_wal');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/test.sqlite');
    final disk = AppDatabase.forTesting(NativeDatabase(file));
    // beforeOpen runs lazily on first use.
    await disk.customSelect('SELECT 1').get();

    final journal =
        await disk.customSelect('PRAGMA journal_mode').getSingle();
    final sync = await disk.customSelect('PRAGMA synchronous').getSingle();
    expect((journal.data.values.first as String).toLowerCase(), 'wal');
    expect(sync.data.values.first, 2, reason: 'synchronous = FULL');
    await disk.close();
  });

  test('a queued sale survives closing and reopening the app', () async {
    final dir = await Directory.systemTemp.createTemp('sp_restart');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/pos.sqlite');

    final first = AppDatabase.forTesting(NativeDatabase(file));
    final api = ApiClient(
        baseUrl: 'http://127.0.0.1:1/api', tokenProvider: () async => 't');
    final repo = SalesRepository(
      api: api,
      db: first,
      products: ProductsRepository(api: api, db: first),
    );
    final sale = await repo.finalizeSale(repo.buildSale(
      cart: [
        CartItem(
            productId: 'p1',
            name: 'Cola',
            sku: 'COLA',
            price: 15,
            quantity: 1,
            stock: 5),
      ],
      subtotal: 15,
      tax: 0,
      discount: 0,
      total: 15,
      amountPaid: 15,
      paymentStatus: 'paid',
    ));
    await first.close();

    final reopened = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(reopened.close);
    final queued = await reopened.dueSyncEntries(now: 1 << 62);
    expect(queued.single.refKey, sale.transactionId);
    expect((await reopened.unsyncedSales()).single.total, 15);
  });

  test('a sale the server already has is cleared, not retried forever',
      () async {
    // 409: the transactionId is already recorded (a replay after a lost
    // response). Treated as success so the queue drains.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      req.response.statusCode = 409;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'message': 'already exists'}));
      await req.response.close();
    });

    final api = ApiClient(
        baseUrl: 'http://${server.address.host}:${server.port}/api',
        tokenProvider: () async => 't');
    final repo = SalesRepository(
        api: api, db: db, products: ProductsRepository(api: api, db: db));
    final sale = await ringUpSale(repo);

    final engine = SyncEngine(db: db, sales: repo, recoverOnStart: false);
    addTearDown(engine.dispose);
    await engine.drain();

    expect(await db.pendingSyncCount(), 0);
    expect(await db.unsyncedSales(), isEmpty,
        reason: 'the sale is on the server — mark it synced');
    final row = await (db.select(db.sales)
          ..where((s) => s.transactionId.equals(sale.transactionId)))
        .getSingle();
    expect(row.synced, 1);
  });

  for (final scenario in [
    (423, 'a current server'),
    (409, 'an older server'),
  ]) {
    test('a sale refused by closed books (${scenario.$2}) is parked, not synced',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.statusCode = scenario.$1;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(
            {'message': 'Books are closed', 'code': 'BOOKS_LOCKED'}));
        await req.response.close();
      });
      final api = ApiClient(
          baseUrl: 'http://${server.address.host}:${server.port}/api',
          tokenProvider: () async => 't');
      final repo = SalesRepository(
          api: api, db: db, products: ProductsRepository(api: api, db: db));
      await ringUpSale(repo);

      final engine = SyncEngine(db: db, sales: repo, recoverOnStart: false);
      addTearDown(engine.dispose);
      await engine.drain();

      expect(await db.unsyncedSales(), isNotEmpty,
          reason: 'the server never recorded it');
      final rows = await db.select(db.syncQueue).get();
      expect(rows.where((r) => r.deadLetter == 1),
          isNotEmpty, reason: 'parked where Diagnostics shows it');
    });
  }

  test('struggling entries are counted so they cannot sit unnoticed', () async {
    final repo = offlineRepo();
    await ringUpSale(repo);
    final entry = (await db.dueSyncEntries(now: 1 << 62)).single;
    for (var i = 0; i < 6; i++) {
      await db.updateSyncFailure(entry.id, 'Cannot reach server', 0);
    }
    expect(await db.strugglingEntryCount(), 1);
    expect(await db.deadLetterCount(), 0);
  });

  test('a sale too old for a cashier is parked with a reason, not retried', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      await r.drain<void>();
      r.response
        ..statusCode = 403
        ..headers.contentType = ContentType.json
        ..write('{"message":"too old","code":"BACKDATE_NEEDS_MANAGER"}');
      await r.response.close();
    });
    final api = ApiClient(
        baseUrl: 'http://127.0.0.1:${server.port}/api',
        tokenProvider: () async => 't');
    final repo = SalesRepository(
        api: api, db: db, products: ProductsRepository(api: api, db: db));
    await ringUpSale(repo);
    final entry = (await db.dueSyncEntries(now: 1 << 62)).single;
    expect(await repo.pushQueueEntry(entry), PushResult.deadLettered);
    expect(await db.deadLetterCount(), 1);

    // A manager signs in and presses Retry: it goes back in the queue.
    await db.retryDeadLetters();
    expect(await db.dueSyncEntries(now: 1 << 62), hasLength(1));
  });

  test('a sale carries the note of the cashier who made it', () {
    final sale = offlineRepo().buildSale(
      cart: const [],
      subtotal: 1,
      tax: 0,
      discount: 0,
      total: 1,
      amountPaid: 1,
      paymentStatus: 'paid',
      soldBy: 'note-of-mary',
    );
    expect(sale.toJson()['soldBy'], 'note-of-mary');
    final user = AppUser.fromJson(
        {'id': 'u', 'name': 'Mary', 'sold_by_token': 'note-of-mary'});
    expect(AppUser.fromJson(user.toJson()).soldByToken, 'note-of-mary');
  });

}
