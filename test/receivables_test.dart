import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/repositories/products_repository.dart';
import 'package:salepilot_desktop/data/repositories/sales_repository.dart';

/// "Record payment" settles OPEN RECEIVABLES, so the list it shows has to be
/// the store's receivables ledger — not the handful of sales this particular
/// till has cached. These tests pin that down, including what happens when the
/// server can't be reached.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding otherwise installs a mock HttpClient that 400s every
  // request, so the loopback server below would never be reached.
  HttpOverrides.global = null;

  late AppDatabase db;
  late HttpServer server;
  late List<String> requestedStatuses;
  late Map<String, List<Map<String, dynamic>>> byStatus;

  Map<String, dynamic> saleJson({
    required String id,
    required String timestamp,
    double total = 100,
    double amountPaid = 0,
    String status = 'unpaid',
    String? customer,
  }) =>
      {
        'transactionId': id,
        'timestamp': timestamp,
        'total': total,
        'subtotal': total,
        'tax': 0,
        'discount': 0,
        'amountPaid': amountPaid,
        'paymentStatus': status,
        'customerName': customer,
        'cart': [
          {'productId': 'p1', 'name': 'Sourdough', 'sku': 'SD', 'price': total, 'quantity': 1, 'stock': 5},
        ],
        'payments': <dynamic>[],
      };

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    requestedStatuses = [];
    byStatus = {'unpaid': [], 'partially_paid': []};

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final status = req.uri.queryParameters['paymentStatus'] ?? '';
      requestedStatuses.add(status);
      final items = byStatus[status] ?? const <Map<String, dynamic>>[];
      req.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'items': items, 'total': items.length, 'page': 1, 'limit': 200}));
      await req.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await db.close();
  });

  SalesRepository repoFor(String baseUrl) {
    final api = ApiClient(baseUrl: baseUrl, tokenProvider: () async => 't');
    return SalesRepository(api: api, db: db, products: ProductsRepository(api: api, db: db));
  }

  SalesRepository onlineRepo() => repoFor('http://127.0.0.1:${server.port}/api');

  /// Nothing listens on port 1 — every request fails at the transport layer,
  /// exactly like trading with no connectivity.
  SalesRepository offlineRepo() => repoFor('http://127.0.0.1:1/api');

  test('lists receivables from the server, oldest debt first', () async {
    byStatus['unpaid'] = [
      saleJson(id: 'new', timestamp: '2026-08-01T10:00:00Z', total: 50),
      saleJson(id: 'old', timestamp: '2026-01-05T10:00:00Z', total: 80),
    ];
    byStatus['partially_paid'] = [
      saleJson(id: 'mid', timestamp: '2026-04-02T10:00:00Z', total: 200, amountPaid: 50, status: 'partially_paid'),
    ];

    final result = await onlineRepo().openReceivables();

    expect(result.fromServer, isTrue);
    // Both open statuses are asked for — a part-paid invoice is still owed.
    expect(requestedStatuses, containsAll(['unpaid', 'partially_paid']));
    expect(result.sales.map((s) => s.transactionId), ['old', 'mid', 'new']);
  });

  test('includes invoices this till never rang up', () async {
    // The whole point: raised on the web app or another terminal, so it is
    // absent from this machine's cache and used to be unpayable here.
    byStatus['unpaid'] = [saleJson(id: 'web-order', timestamp: '2026-03-01T10:00:00Z')];

    final result = await onlineRepo().openReceivables();

    expect(result.sales.single.transactionId, 'web-order');
    // Cached on the way through, so recording a payment has a row to update.
    final cached = await db.recentSales(limit: 10);
    expect(cached.map((r) => r.transactionId), contains('web-order'));
  });

  test('shows who owes the money, from the customer snapshot on the sale', () async {
    // `GET /sales` returns NO `customerName` column — the name it has lives in
    // the `customerDetails` snapshot. Reading only `customerName` made every
    // invoice on the receivables list read "Walk-in", which is useless when the
    // whole point is knowing who to chase.
    final row = saleJson(id: 'inv-1', timestamp: '2026-03-01T10:00:00Z')
      ..remove('customerName')
      ..['customerId'] = 'cus-9'
      ..['customerDetails'] = {'name': 'B2B Buyer Test', 'email': 'b2b@example.com', 'phone': null};
    byStatus['unpaid'] = [row];

    final result = await onlineRepo().openReceivables();

    expect(result.sales.single.customerName, 'B2B Buyer Test');
    expect(result.sales.single.customerId, 'cus-9');

    // And it survives into the cache, so the name is still right offline.
    final cached = await db.recentSales(limit: 10);
    expect(cached.single.customerName, 'B2B Buyer Test');
  });

  test('a genuine walk-in stays nameless rather than inventing one', () async {
    final row = saleJson(id: 'inv-2', timestamp: '2026-03-01T10:00:00Z')
      ..remove('customerName')
      ..['customerDetails'] = null;
    byStatus['unpaid'] = [row];

    expect((await onlineRepo().openReceivables()).sales.single.customerName, isNull);
  });

  test('a settled invoice never appears, even if the server returns it', () async {
    byStatus['unpaid'] = [
      saleJson(id: 'settled', timestamp: '2026-03-01T10:00:00Z', total: 100, amountPaid: 100),
      saleJson(id: 'owing', timestamp: '2026-03-02T10:00:00Z', total: 100, amountPaid: 40),
    ];

    final result = await onlineRepo().openReceivables();

    expect(result.sales.map((s) => s.transactionId), ['owing']);
  });

  test('falls back to the cache when the server is unreachable, and says so', () async {
    final repo = offlineRepo();
    // A sale rung up on this till that was never paid.
    await repo.finalizeSale(repo.buildSale(
      cart: [CartItem(productId: 'p1', name: 'Cola', sku: 'C', price: 30, quantity: 1, stock: 4)],
      subtotal: 30, tax: 0, discount: 0, total: 30, amountPaid: 0, paymentStatus: 'unpaid',
    ));

    final result = await repo.openReceivables();

    expect(result.fromServer, isFalse, reason: 'the till must be able to tell the cashier the list is partial');
    expect(result.sales.single.total, 30);
  });

  test('a payment taken offline is not overwritten by the server copy', () async {
    // The invoice exists on the server as fully unpaid...
    byStatus['unpaid'] = [saleJson(id: 'inv-1', timestamp: '2026-03-01T10:00:00Z', total: 100)];
    final repo = onlineRepo();
    final first = await repo.openReceivables();

    // ...the cashier takes K40 against it while the queue is still draining...
    await repo.recordPayment(sale: first.sales.single, amount: 40, method: 'Cash');

    // ...and the list is refreshed before that payment has reached the server.
    final second = await repo.openReceivables();

    // The local record wins: the K40 is still there, so it can't be taken twice.
    expect(second.sales.single.amountPaid, 40);
    expect(second.sales.single.total - second.sales.single.amountPaid, 60);
  });
}
