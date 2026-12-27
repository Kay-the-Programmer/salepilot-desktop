import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/repositories/categories_repository.dart';
import 'package:salepilot_desktop/data/repositories/customers_repository.dart';
import 'package:salepilot_desktop/data/repositories/products_repository.dart';
import 'package:salepilot_desktop/data/repositories/sales_repository.dart';
import 'package:salepilot_desktop/data/repositories/settings_repository.dart';
import 'package:salepilot_desktop/data/models/sale.dart';

/// The server, as far as lists go: names each answer for the person asking, and
/// says "not modified" to somebody who already holds it.
class _Server {
  _Server(this._http) {
    _http.listen(_answer);
  }

  final HttpServer _http;
  String get base => 'http://${_http.address.host}:${_http.port}/api';

  /// Counts changes, as the database triggers do.
  int changes = 1;
  bool namesVersions = true;
  int? listStatus;

  /// What a queued change is answered with.
  int writeStatus = 200;

  Object products = [_product('p1', stock: 5), _product('p2', stock: 8)];
  Object customers = [
    {'id': 'c1', 'name': 'Mary'},
  ];
  Object categories = [
    {'id': 'k1', 'name': 'Drinks'},
  ];
  Object settings = {'name': 'Kay Shop'};

  /// (path, whether the list itself was sent)
  final lists = <(String, bool)>[];
  int sent(String path) => lists.where((l) => l.$1 == path && l.$2).length;
  int asked(String path) => lists.where((l) => l.$1 == path).length;

  Future<void> _answer(HttpRequest req) async {
    final res = req.response;
    final path = req.uri.path.replaceFirst('/api', '');
    res.headers.contentType = ContentType.json;
    if (req.method != 'GET') {
      await req.drain<void>();
      res.statusCode = writeStatus;
      if (writeStatus < 300) changes++;
      res.write(jsonEncode({'message': 'answer'}));
      return res.close();
    }
    if (listStatus != null) {
      res.statusCode = listStatus!;
      res.write('{"message":"No"}');
      return res.close();
    }
    final etag = 'W/"${req.headers.value('authorization')}-$path-$changes"';
    if (namesVersions) {
      res.headers.set('etag', etag);
      if (req.headers.value('if-none-match') == etag) {
        lists.add((path, false));
        res.statusCode = 304;
        return res.close();
      }
    }
    lists.add((path, true));
    res.write(jsonEncode(switch (path) {
      '/products' => products,
      '/customers' => customers,
      '/categories' => categories,
      _ => settings,
    }));
    return res.close();
  }
}

Map<String, Object> _product(String id, {num stock = 5}) =>
    {'id': id, 'name': 'Item $id', 'sku': id, 'price': 10, 'stock': stock};

/// A list is downloaded only when it changed, and never at the price of showing
/// something the server does not have.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late AppDatabase db;
  late _Server server;
  var user = 'mary|admin';

  setUp(() async {
    user = 'mary|admin';
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    server = _Server(http);
  });
  tearDown(() => db.close());

  ApiClient api() => ApiClient(baseUrl: server.base, tokenProvider: () async => user);
  ProductsRepository products([AppDatabase? at]) =>
      ProductsRepository(api: api(), db: at ?? db, viewer: () => user);
  SalesRepository sales() => SalesRepository(api: api(), db: db, products: products());

  Future<double> stock(String id) async => (await db.productById(id))!.stock;

  /// Send everything waiting, as the sync engine does.
  Future<void> drain() async {
    for (final e in await db.dueSyncEntries(now: 1 << 52)) {
      await sales().pushQueueEntry(e);
    }
  }

  test('an unchanged list is not downloaded again, and its rows stay', () async {
    expect(await products().pullFromServer(), 2);
    server.products = 'must not be read';

    expect(await products().pullFromServer(), 2);

    expect(server.sent('/products'), 1);
    expect(server.asked('/products'), 2);
    expect(await stock('p1'), 5);
    expect(await products().lastCatalogPull(), isNotNull);
  });

  test('a changed list is downloaded', () async {
    await products().pullFromServer();
    server
      ..products = [_product('p1', stock: 3)]
      ..changes += 1;

    expect(await products().pullFromServer(), 1);
    expect(await stock('p1'), 3);
    expect(await db.productById('p2'), isNull);
    await products().pullFromServer();
    expect(server.sent('/products'), 2, reason: 'the new version was saved');
  });

  test('customers, categories and settings are reused too', () async {
    final customers = CustomersRepository(api: api(), db: db, viewer: () => user);
    final categories = CategoriesRepository(api: api(), db: db, viewer: () => user);
    final settings = SettingsRepository(api: api(), db: db, viewer: () => user);
    Future<String> pullAll() async {
      await customers.pullFromServer();
      await categories.pullFromServer();
      return jsonEncode((await settings.pullFromServer()).toJson());
    }

    final first = await pullAll();
    expect(await pullAll(), first);
    for (final path in ['/customers', '/categories', '/settings']) {
      expect((server.sent(path), server.asked(path)), (1, 2), reason: path);
    }
    expect((await db.allCustomers()).single.name, 'Mary');
    expect((await db.allCategories()).single.name, 'Drinks');

    // The server refused the change, so the list says nothing new. Whatever was
    // written here must still not pass for the server's copy.
    server.writeStatus = 500;
    await customers.createCustomer(name: 'Only here');
    // A category that was not saved is not written here at all.
    await expectLater(categories.createCategory(name: 'Only here'), throwsA(isA<ApiException>()));
    expect((await db.allCategories()).single.name, 'Drinks');
    await pullAll();
    expect(server.sent('/customers'), 2);
    expect(server.sent('/categories'), 1);
    expect(server.sent('/settings'), 1);
  });

  test('an edit the server refuses does not stay on screen', () async {
    await products().pullFromServer();
    await products().adjustStock(productId: 'p1', newAbsoluteStock: 99, reason: 'Count');

    // Still waiting to be sent: kept, and the pull that kept it is not the
    // server's list.
    await products().pullFromServer();
    expect(await stock('p1'), 99);
    expect(await db.savedVersion('products', user), isNull);

    server.writeStatus = 400;
    await drain();
    expect(await db.deadLetterCount(), 1);

    await products().pullFromServer();
    expect(await stock('p1'), 5, reason: "the server's version never moved");
    await products().pullFromServer();
    expect(server.sent('/products'), 3, reason: 'and now it can be reused again');
  });

  test('a refused delete brings the product back', () async {
    await products().pullFromServer();
    await products().deleteProduct('p1');
    server.writeStatus = 400;
    await drain();

    await products().pullFromServer();
    expect(await db.productById('p1'), isNotNull);
  });

  test('a sale that never reaches the server gives its stock back', () async {
    await products().pullFromServer();
    final till = sales();
    await till.finalizeSale(till.buildSale(
      cart: [
        CartItem.fromJson({'productId': 'p1', 'name': 'Item', 'sku': 'p1', 'price': 10, 'quantity': 2}),
      ],
      subtotal: 20, tax: 0, discount: 0, total: 20, amountPaid: 20, paymentStatus: 'paid',
    ));
    expect(await stock('p1'), 3);

    server.writeStatus = 400;
    await drain();
    await products().pullFromServer();
    expect(await stock('p1'), 5);
  });

  test('somebody else, or the same person in a new role, downloads their own', () async {
    await products().pullFromServer();
    for (final next in ['john|staff', 'mary|staff', 'mary|admin']) {
      user = next;
      expect(await db.savedVersion('products', user), isNull, reason: next);
      await products().pullFromServer();
    }
    expect(server.sent('/products'), 4);
  });

  test('each shop keeps its own', () async {
    await products().pullFromServer();
    final other = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(other.close);
    await products(other).pullFromServer();
    expect(server.sent('/products'), 2);
    await products().pullFromServer();
    expect(server.sent('/products'), 2, reason: 'the first shop is still good');
  });

  test('a server that names no versions is downloaded from as before', () async {
    await products().pullFromServer();
    server
      ..namesVersions = false
      ..products = [_product('p1', stock: 1)];
    await products().pullFromServer();
    await products().pullFromServer();
    expect(server.sent('/products'), 3);
    expect(await stock('p1'), 1);
    expect(await db.savedVersion('products', user), isNull);
  });

  test('a refusal leaves the saved copy, and the version, alone', () async {
    await products().pullFromServer();
    server.listStatus = 403;
    await expectLater(products().pullFromServer(), throwsA(isA<ApiException>()));
    expect(await stock('p1'), 5);
    server.listStatus = null;
    await products().pullFromServer();
    expect(server.sent('/products'), 1);
  });

  test('an answer that is not a list is never remembered as one', () async {
    final customers = CustomersRepository(api: api(), db: db, viewer: () => user);
    server.customers = {'message': 'odd'};
    await customers.pullFromServer();
    server.customers = [
      {'id': 'c1', 'name': 'Mary'},
    ];
    await customers.pullFromServer();
    expect(await db.allCustomers(), hasLength(1));
  });
}
