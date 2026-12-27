import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:salepilot_desktop/app_providers.dart';
import 'package:salepilot_desktop/core/stock/product_checks.dart';
import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/repositories/categories_repository.dart';
import 'package:salepilot_desktop/data/repositories/customers_repository.dart';
import 'package:salepilot_desktop/features/inventory/checks/stock_desk.dart';
import 'package:salepilot_desktop/features/inventory/checks/till_stock_desk.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/repositories/products_repository.dart';
import 'package:salepilot_desktop/data/repositories/sales_repository.dart';
import 'package:salepilot_desktop/data/repositories/stock_take_repository.dart';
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
  final keys = <String?>[];
  late final HttpServer _server;

  Future<String> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      final body = raw.isEmpty ? <String, dynamic>{} : jsonDecode(raw);
      keys.add(req.headers.value('x-idempotency-key'));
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
    await db.updateProductRow('p1', const ProductsCompanion(stock: Value(8)));
    await w.products.moveStock(
        productId: 'p1', change: 24, reason: 'Receiving Stock', note: 'Invoice 7');
    await w.engine.drain();

    final patch = stub.hits.singleWhere((h) => h.method == 'PATCH');
    // The server compares this exact text to book it as a purchase.
    expect(patch.body,
        {'newQuantity': 24, 'reason': 'Receiving Stock', 'mode': 'delta'});
    final row = await db.productById('p1');
    expect(row!.stock, 32);
    await w.engine.dispose();
  });

  test('a loss is sent by how many went, so another till keeps its sales', () async {
    final stub = _StubServer((m, p) => (200, {'id': 'p1'}));
    final base = await stub.start();
    addTearDown(stub.stop);

    await seedProduct('p1', 3);
    final w = wire(base);
    await w.products.moveStock(productId: 'p1', change: -5, reason: 'Damaged Goods');
    await w.engine.drain();

    expect(stub.hits.singleWhere((h) => h.method == 'PATCH').body,
        {'newQuantity': -5, 'reason': 'Damaged Goods', 'mode': 'delta'});
    // The server stops at none left, so the till shows the same.
    expect((await db.productById('p1'))!.stock, 0);
    await w.engine.dispose();
  });

  test('a new cost sends only the cost and how it is bought', () async {
    final stub = _StubServer((m, p) => (200, {'id': 'p1'}));
    final base = await stub.start();
    addTearDown(stub.stop);

    await seedProduct('p1', 3);
    final w = wire(base);
    await w.products.updateMoney('p1', costPrice: 10, unitsPerBox: 24, boxCost: 240);
    await w.engine.drain();

    final put = stub.hits.singleWhere((h) => h.method == 'PUT');
    expect(put.path, '/api/products/p1');
    expect(put.body, {'costPrice': 10, 'unitsPerCarton': 24, 'cartonPrice': 240});
    final row = await db.productById('p1');
    expect((row!.price, row.costPrice, row.boxCost), (10, 10, 240));
    await w.engine.dispose();
  });

  test('a stock take corrects by what was missing, not back to the count', () async {
    final stub = _StubServer((m, p) => (200, {'id': 'p1'}));
    final base = await stub.start();
    addTearDown(stub.stop);

    await seedProduct('p1', 10);
    final w = wire(base);
    final take = StockTakeRepository(db: db, products: w.products);
    await take.start();
    // Two sold before this shelf was reached: 8 is what should be there.
    await db.updateProductRow('p1', const ProductsCompanion(stock: Value(8)));
    await take.recordCount('p1', 7);
    // Three more sold before the count is finished.
    await db.updateProductRow('p1', const ProductsCompanion(stock: Value(5)));
    await take.finalize();
    await w.engine.drain();

    expect(stub.hits.singleWhere((h) => h.method == 'PATCH').body,
        {'newQuantity': 4, 'reason': 'Stock Count', 'mode': 'absolute'});
    expect((await db.productById('p1'))!.stock, 4);
    await w.engine.dispose();
  });

  test('a SKU already taken is said, not saved as a product only here', () async {
    final stub = _StubServer((m, p) => (409, {'message': 'A product with this SKU already exists.'}));
    final base = await stub.start();
    addTearDown(stub.stop);
    final w = wire(base);
    await expectLater(
      w.products.createProduct(name: 'Fanta', sku: 'COLA', categoryId: 'c', price: 5),
      throwsA(isA<ApiException>()),
    );
    expect(await w.products.watchAll().first, isEmpty);
    expect(await db.pendingSyncCount(), 0);
    await w.engine.dispose();
  });

  test('a product added offline is sold under the id the shop gave it', () async {
    var up = false;
    final stub = _StubServer((m, p) => !up
        ? (503, {'message': 'down'})
        : p.endsWith('/products') ? (201, {'id': 'srv1'}) : (201, {'ok': true}));
    final base = await stub.start();
    addTearDown(stub.stop);
    final w = wire(base);
    final added = await w.products.createProduct(name: 'Fanta', sku: 'F', categoryId: 'c', price: 5, initialStock: 9);
    expect(added.id, startsWith('local-'));
    final firstKey = (await db.select(db.syncQueue).get()).single.idempotencyKey;
    expect(stub.keys.single, firstKey, reason: 'a replay must be recognised');

    final sales = SalesRepository(api: ApiClient(baseUrl: base, tokenProvider: () async => 't'), db: db, products: w.products);
    Sale sale() => sales.buildSale(
          cart: [CartItem(productId: added.id, name: 'Fanta', sku: 'F', price: 5, quantity: 2, stock: 9, unitOfMeasure: 'unit')],
          subtotal: 10, tax: 0, discount: 0, total: 10, amountPaid: 10, paymentStatus: 'paid');
    await sales.finalizeSale(sale());
    up = true;
    await w.engine.drain();
    // A basket that was still open when the product landed.
    await sales.finalizeSale(sale());
    await w.engine.drain();

    final sold = stub.hits.where((h) => h.path.endsWith('/sales')).toList();
    expect(sold.map((h) => (h.body['cart'] as List).single['productId']), ['srv1', 'srv1']);
    expect((await db.productById('srv1'))!.stock, 5);
    await w.engine.dispose();
  });

  test('an edit the shop refuses is set aside in sight, not called done', () async {
    final stub = _StubServer((m, p) => (409, {'message': 'SKU taken'}));
    final base = await stub.start();
    addTearDown(stub.stop);
    await seedProduct('p1', 3);
    final w = wire(base);
    await w.products.updateMoney('p1', price: 12);
    await w.engine.drain();
    expect(await db.deadLetterCount(), 1);
    await w.engine.dispose();
  });

  test('a refused stock change is undone here, and the sale beside it is not', () async {
    final stub = _StubServer((m, p) => (400, {'message': 'Not allowed.'}));
    final base = await stub.start();
    addTearDown(stub.stop);
    await seedProduct('p1', 10);
    final w = wire(base);
    final container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      productsRepositoryProvider.overrideWithValue(w.products),
      syncEngineProvider.overrideWithValue(w.engine),
    ]);
    addTearDown(container.dispose);
    const item = CheckItem(id: 'p1', name: 'Cola', price: 10, stock: 10);
    await expectLater(
      container.read(stockDeskProvider).move(item, 24, reasonDelivery),
      throwsA(isA<DeskException>().having((e) => e.message, 'message', 'Not allowed.')),
    );
    expect((await db.productById('p1'))!.stock, 10);
    expect(await db.deadLetterCount(), 0);
    await w.engine.dispose();
  });

  test('a sale to a customer added offline leaves out the id only this till has', () async {
    final w = wire('http://localhost:1/api');
    final sales = SalesRepository(api: ApiClient(baseUrl: 'http://localhost:1/api', tokenProvider: () async => 't'), db: db, products: w.products);
    await sales.finalizeSale(sales.buildSale(
      cart: [CartItem(productId: 'p1', name: 'Cola', sku: 'C', price: 5, quantity: 1, stock: 9, unitOfMeasure: 'unit')],
      subtotal: 5, tax: 0, discount: 0, total: 5, amountPaid: 5, paymentStatus: 'paid',
      customerId: 'local-1', customerName: 'Mary', customerPhone: '0977000001'));
    final sent = jsonDecode((await db.select(db.syncQueue).get()).single.bodyJson) as Map;
    expect(sent.containsKey('customerId'), isFalse);
    expect((sent['customerName'], sent['customerPhone']), ('Mary', '0977000001'));
    await w.engine.dispose();
  });

  test('a payment saved again after no answer carries the same key', () async {
    var status = 504;
    final stub = _StubServer((m, p) => (status, {'message': 'x'}));
    final base = await stub.start();
    addTearDown(stub.stop);
    final api = ApiClient(baseUrl: base, tokenProvider: () async => 't');
    Future<void> pay() => api.post('/customers/c1/payments', body: {'amount': 50});
    await expectLater(pay(), throwsA(isA<ApiException>()));
    status = 201;
    await pay();
    await pay();
    expect(stub.keys[0], isNotNull);
    expect(stub.keys[1], stub.keys[0], reason: 'the same payment');
    expect(stub.keys[2], isNot(stub.keys[0]), reason: 'another payment of the same amount');
  });

  test('a refused category or customer is not made up on this till', () async {
    final stub = _StubServer((m, p) => (403, {'message': 'Not allowed.'}));
    final base = await stub.start();
    addTearDown(stub.stop);
    final api = ApiClient(baseUrl: base, tokenProvider: () async => 't');
    await expectLater(CategoriesRepository(api: api, db: db).createCategory(name: 'Drinks'), throwsA(isA<ApiException>()));
    await expectLater(CustomersRepository(api: api, db: db).createCustomer(name: 'Mary'), throwsA(isA<ApiException>()));
    expect(await db.select(db.categories).get(), isEmpty);
    expect(await db.select(db.customers).get(), isEmpty);
  });

  test('a till on the last version keeps its products when it updates', () async {
    final dir = await Directory.systemTemp.createTemp('till');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/till.db');
    final old = AppDatabase.forTesting(NativeDatabase(file));
    await old.upsertProducts([
      ProductsCompanion.insert(id: 'p1', name: 'Cola', sku: 'C', price: 10, stock: 4),
    ]);
    await old.customStatement('ALTER TABLE products DROP COLUMN variant_group_id');
    await old.customStatement('PRAGMA user_version = 8');
    await old.close();
    final now = AppDatabase.forTesting(NativeDatabase(file));
    final row = await now.productById('p1');
    expect((row!.name, row.stock, row.variantGroupId), ('Cola', 4, null));
    await now.close();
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

  test('only what an edit emptied is sent as blank', () async {
    await seedProduct('p1', 5);
    await db.updateProductRow('p1', const ProductsCompanion(barcode: Value('123'), reorderPoint: Value(4)));
    await wire('http://127.0.0.1:9/api').products.updateProduct(
          productId: 'p1', name: 'Cola', sku: 'COLA', price: 10, description: '', unitOfMeasure: 'unit',
        );
    final body = jsonDecode((await db.select(db.syncQueue).get()).last.bodyJson) as Map;
    expect(body['barcode'], '');
    expect(body['reorderPoint'], '');
    // It had no brand here; one added elsewhere is not wiped.
    expect(body['brand'], isNull);
  });
}
