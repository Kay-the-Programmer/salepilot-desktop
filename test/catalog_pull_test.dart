import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/repositories/products_repository.dart';

/// Catalog refresh rules. The list on screen is served from SQLite, so a pull
/// must reconcile that cache in place: never blank it, never lose an un-pushed
/// local edit, and never mistake a broken response for an empty store.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() async => db.close());

  /// Serves [payload] and counts how many times it was asked for.
  Future<(String, int Function())> serve(Object? payload) async {
    var hits = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      hits++;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(payload));
      await req.response.close();
    });
    return ('http://${server.address.host}:${server.port}/api', () => hits);
  }

  ProductsRepository repoFor(String base) => ProductsRepository(
        api: ApiClient(baseUrl: base, tokenProvider: () async => 't'),
        db: db,
      );

  Map<String, dynamic> product(String id, {String name = 'Cola', num stock = 5}) =>
      {'id': id, 'name': name, 'sku': 'SKU-$id', 'price': 10, 'stock': stock};

  Future<void> seed(String id, {double stock = 1, String name = 'Old'}) {
    return db.upsertProducts([
      ProductsCompanion.insert(
          id: id, name: name, sku: 'SKU-$id', price: 10, stock: stock),
    ]);
  }

  test('server rows are upserted and removed rows are dropped', () async {
    await seed('keep');
    await seed('gone');
    final (base, _) = await serve([product('keep', name: 'Cola'), product('new')]);

    final count = await repoFor(base).pullFromServer();

    expect(count, 2);
    expect((await db.productById('keep'))!.name, 'Cola');
    expect(await db.productById('new'), isNotNull);
    expect(await db.productById('gone'), isNull,
        reason: 'deleted on the server → deleted locally');
  });

  test('a product with a queued change is not overwritten by the pull',
      () async {
    await seed('p1', stock: 99, name: 'Local edit');
    await db.enqueueSync(SyncQueueCompanion.insert(
      endpoint: '/products/p1/stock',
      method: const Value('PATCH'),
      bodyJson: '{}',
      createdAt: 1,
    ));
    final (base, _) = await serve([product('p1', name: 'Server name', stock: 5)]);

    await repoFor(base).pullFromServer();

    final row = (await db.productById('p1'))!;
    expect(row.stock, 99, reason: 'the un-pushed local value must survive');
    expect(row.name, 'Local edit');
  });

  test('a locally-created product is never deleted by a pull', () async {
    await seed('local-abc');
    await seed('server-1');
    final (base, _) = await serve([product('server-1')]);

    await repoFor(base).pullFromServer();

    expect(await db.productById('local-abc'), isNotNull,
        reason: 'not on the server *yet* is not the same as deleted');
  });

  test('the pull no longer defers while a mutation is queued', () async {
    // The old behaviour returned -1 and skipped the refresh entirely, so one
    // stuck adjustment froze the catalog indefinitely.
    await db.enqueueSync(SyncQueueCompanion.insert(
      endpoint: '/products/other/stock',
      method: const Value('PATCH'),
      bodyJson: '{}',
      createdAt: 1,
    ));
    final (base, _) = await serve([product('p1'), product('p2')]);

    expect(await repoFor(base).pullFromServer(), 2);
    expect(await db.productById('p1'), isNotNull);
  });

  test('an unrecognized response never wipes the catalog', () async {
    await seed('p1');
    final (base, _) = await serve({'message': 'Store context required'});

    await expectLater(repoFor(base).pullFromServer(), throwsA(isA<ApiException>()));
    expect(await db.productById('p1'), isNotNull);
  });

  test('concurrent refreshes share a single request', () async {
    final (base, hits) = await serve([product('p1')]);
    final repo = repoFor(base);

    await Future.wait([
      repo.pullFromServer(),
      repo.pullFromServer(),
      repo.pullFromServer(),
    ]);

    expect(hits(), 1, reason: 'POS, inventory and the timer must not stampede');
    // A later refresh is a fresh request, not a cached result.
    await repo.pullFromServer();
    expect(hits(), 2);
  });

  test('a successful pull records when the catalog was last refreshed',
      () async {
    final (base, _) = await serve([product('p1')]);
    final repo = repoFor(base);
    expect(await repo.lastCatalogPull(), isNull);

    await repo.pullFromServer();

    final at = await repo.lastCatalogPull();
    expect(at, isNotNull);
    expect(DateTime.now().difference(at!).inMinutes, 0);
  });
}
