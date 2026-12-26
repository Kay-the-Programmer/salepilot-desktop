import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/repositories/products_repository.dart';
import 'package:salepilot_desktop/data/repositories/sales_repository.dart';
import 'package:salepilot_desktop/data/sync/sync_engine.dart';

/// One request the stub server saw.
class _Hit {
  _Hit(this.method, this.path, this.body);
  final String method;
  final String path;
  final Map<String, dynamic> body;
}

/// Minimal stand-in for s-back: records every request and answers according to
/// [respond] so we can assert what the desktop actually puts on the wire.
class _StubServer {
  _StubServer(this.respond);

  /// path → (status, jsonBody)
  final (int, Object?) Function(String method, String path) respond;

  final hits = <_Hit>[];
  late final HttpServer _server;

  Future<String> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      final body = raw.isEmpty ? <String, dynamic>{} : jsonDecode(raw);
      hits.add(_Hit(req.method, req.uri.path,
          body is Map ? Map<String, dynamic>.from(body) : {}));
      final (status, payload) = respond(req.method, req.uri.path);
      req.response.statusCode = status;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(payload ?? {'message': 'stub'}));
      await req.response.close();
    });
    return 'http://${_server.address.host}:${_server.port}/api';
  }

  Future<void> stop() => _server.close(force: true);
}

void main() {
  // SyncEngine listens on connectivity_plus' EventChannel — needs a binding.
  TestWidgetsFlutterBinding.ensureInitialized();
  // flutter_test stubs out HttpClient; these tests talk to a real loopback stub.
  HttpOverrides.global = null;

  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() async => db.close());

  Future<void> seedProduct(String id, double stock) async {
    await db.upsertProducts([
      ProductsCompanion.insert(
        id: id,
        name: 'Cola',
        sku: 'COLA',
        price: 10,
        stock: stock,
      ),
    ]);
  }

  ({ProductsRepository products, SyncEngine engine}) wire(String baseUrl) {
    final api = ApiClient(baseUrl: baseUrl, tokenProvider: () async => 't');
    final products = ProductsRepository(api: api, db: db);
    final sales = SalesRepository(api: api, db: db, products: products);
    return (
      products: products,
      // Recovery runs on its own schedule in the app; these tests drive drain()
      // explicitly so the assertions aren't racing a background pass.
      engine: SyncEngine(db: db, sales: sales, recoverOnStart: false),
    );
  }

  test('stock adjustment reaches the server as an absolute PATCH', () async {
    final stub = _StubServer((m, p) => (200, {'id': 'p1', 'stock': 7}));
    final base = await stub.start();
    addTearDown(stub.stop);

    await seedProduct('p1', 10);
    final w = wire(base);
    await w.products.adjustStock(
        productId: 'p1', newAbsoluteStock: 7, reason: 'Stock Count');
    await w.engine.drain();

    final patch = stub.hits.singleWhere((h) => h.method == 'PATCH');
    expect(patch.path, '/api/products/p1/stock');
    expect(patch.body['newQuantity'], 7);
    expect(patch.body['mode'], 'absolute');
    expect(await db.pendingSyncCount(), 0, reason: 'entry should be cleared');
    await w.engine.dispose();
  });

  test('a delivery is sent as goods bought, by how many arrived', () async {
    final stub = _StubServer((m, p) => (200, {'id': 'p1'}));
    final base = await stub.start();
    addTearDown(stub.stop);

    await seedProduct('p1', 10);
    final w = wire(base);
    // The screen was opened at 10; a sale has since taken it to 8.
    final seen = (await w.products.watchAll().first).single;
    await db.updateProductRow('p1', const ProductsCompanion(stock: Value(8)));
    await w.products.receiveShipment(
        product: seen, boxesReceived: 2, unitsPerBox: 12, note: 'Invoice 7');
    await w.engine.drain();

    final patch = stub.hits.singleWhere((h) => h.method == 'PATCH');
    // The server compares this exact text to book it as a purchase.
    expect(patch.body,
        {'newQuantity': 24, 'reason': 'Receiving Stock', 'mode': 'delta'});
    final row = await db.productById('p1');
    expect(row!.stock, 32);
    expect(row.unitsPerBox, 12);
    await w.engine.dispose();
  });

  test('a blocked entry does not strand stock adjustments behind it', () async {
    // The sale is 403-blocked (never dead-letters by design). Before the fix
    // drain() broke on it and every later adjustment sat in the queue forever.
    final stub = _StubServer((m, p) =>
        p.endsWith('/sales') ? (403, {'message': 'Forbidden'}) : (200, {'id': 'p1'}));
    final base = await stub.start();
    addTearDown(stub.stop);

    await seedProduct('p1', 10);
    await db.enqueueSync(SyncQueueCompanion.insert(
      endpoint: '/sales',
      bodyJson: '{}',
      createdAt: 1,
    ));

    final w = wire(base);
    await w.products.adjustStock(
        productId: 'p1', newAbsoluteStock: 4, reason: 'Stock Count');
    await w.engine.drain();

    expect(stub.hits.any((h) => h.path == '/api/products/p1/stock'), isTrue,
        reason: 'adjustment must be attempted despite the blocked sale ahead');
    expect(await db.pendingSyncCount(), 1, reason: 'only the sale remains');
    await w.engine.dispose();
  });

  test('adjustment on an offline-created product syncs once the create lands',
      () async {
    final stub = _StubServer((m, p) =>
        p == '/api/products' ? (201, {'id': 'srv-9'}) : (200, {'id': 'srv-9'}));
    final base = await stub.start();
    addTearDown(stub.stop);

    // Create offline: the POST fails, so the product gets a local-* id.
    final offline = ApiClient(
        baseUrl: 'http://127.0.0.1:1/api', tokenProvider: () async => 't');
    final created = await ProductsRepository(api: offline, db: db).createProduct(
      name: 'New',
      sku: 'NEW',
      categoryId: 'c1',
      price: 5,
      initialStock: 2,
    );
    expect(created.id, startsWith('local-'));

    final w = wire(base);
    await w.products
        .adjustStock(productId: created.id, newAbsoluteStock: 12, reason: 'Stock Count');
    await w.engine.drain();

    final patch = stub.hits.where((h) => h.method == 'PATCH').toList();
    expect(patch, hasLength(1));
    expect(patch.single.path, '/api/products/srv-9/stock',
        reason: 'the local id must be remapped to the server id');
    expect(patch.single.body['newQuantity'], 12);
    expect(await db.productById('srv-9'), isNotNull);
    expect(await db.productById(created.id), isNull);
    await w.engine.dispose();
  });

  test('a rejected adjustment is counted as failed, not silently dropped',
      () async {
    final stub = _StubServer((m, p) => (400, {'message': 'newQuantity required'}));
    final base = await stub.start();
    addTearDown(stub.stop);

    await seedProduct('p1', 10);
    final w = wire(base);
    await w.products.adjustStock(
        productId: 'p1', newAbsoluteStock: 3, reason: 'Stock Count');
    await w.engine.drain();

    expect(await db.pendingSyncCount(), 0);
    expect(await db.failedProductMutationCount(), 1,
        reason: 'operator must be able to see it never reached the server');
    await w.engine.dispose();
  });

  test('remapProductId carries the local movement history over', () async {
    await seedProduct('local-x', 5);
    await db.insertStockMovement(StockMovementsCompanion.insert(
      productId: 'local-x',
      productName: 'Cola',
      delta: 2,
      previousStock: 3,
      newStock: 5,
      reason: 'Stock Count',
      createdAt: 1,
      synced: const Value(1),
    ));
    await db.remapProductId('local-x', 'srv-1');

    final moves = await db.watchStockMovements(productId: 'srv-1').first;
    expect(moves, hasLength(1));
    expect(await db.productById('local-x'), isNull);
  });
}
