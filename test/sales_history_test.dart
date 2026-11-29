import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/repositories/products_repository.dart';
import 'package:salepilot_desktop/data/repositories/sales_repository.dart';

/// The till's sales history, and the reprint that is the reason for it.
///
/// Two things have to hold or the screen misleads a cashier at the counter: a
/// sale rung up here must be findable with no connection at all, and a sale
/// rung up somewhere else must appear once there is one. The third is quieter
/// but worse if wrong — a receipt reprinted next week must still name the
/// cashier who served the customer.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding otherwise installs a mock HttpClient that 400s every
  // request, so the loopback server below would never be reached.
  HttpOverrides.global = null;

  late AppDatabase db;
  late HttpServer server;
  late List<Map<String, dynamic>> serverSales;

  Map<String, dynamic> saleJson({
    required String id,
    required String timestamp,
    double total = 100,
    double amountPaid = 100,
    String status = 'paid',
    String? customer,
    String? attendedBy,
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
        'attendedBy': ?attendedBy,
        'cart': [
          {'productId': 'p1', 'name': 'Sourdough', 'sku': 'SD', 'price': total, 'quantity': 1, 'stock': 5},
        ],
        'payments': <dynamic>[],
      };

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    serverSales = [];

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({
          'items': serverSales,
          'total': serverSales.length,
          'page': 1,
          'limit': 200,
        }));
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

  Future<void> cacheLocalSale({
    required String id,
    required String timestamp,
    double total = 100,
    String? attendedBy,
  }) async {
    final json = saleJson(id: id, timestamp: timestamp, total: total, attendedBy: attendedBy);
    await db.insertSale(SalesCompanion.insert(
      transactionId: id,
      timestamp: timestamp,
      payloadJson: jsonEncode(json),
      total: total,
      customerName: const Value(null),
    ));
  }

  test('shows this till\'s sales with no connection at all', () async {
    await cacheLocalSale(id: 'local-1', timestamp: '2026-08-01T10:00:00Z');

    final result = await offlineRepo().history();

    // The counter still has to be able to reprint during an outage — that is
    // when a printer jam is least convenient.
    expect(result.fromServer, isFalse);
    expect(result.sales.single.transactionId, 'local-1');
  });

  test('folds in sales rung up on another till once online', () async {
    await cacheLocalSale(id: 'local-1', timestamp: '2026-08-01T10:00:00Z');
    serverSales = [saleJson(id: 'other-till', timestamp: '2026-08-02T10:00:00Z')];

    final result = await onlineRepo().history();

    expect(result.fromServer, isTrue);
    expect(
      result.sales.map((s) => s.transactionId),
      containsAll(['local-1', 'other-till']),
    );
  });

  test('lists newest first, which is what a counter is looking for', () async {
    await cacheLocalSale(id: 'older', timestamp: '2026-08-01T10:00:00Z');
    await cacheLocalSale(id: 'newer', timestamp: '2026-08-03T10:00:00Z');
    await cacheLocalSale(id: 'middle', timestamp: '2026-08-02T10:00:00Z');

    final result = await offlineRepo().history();

    expect(result.sales.map((s) => s.transactionId), ['newer', 'middle', 'older']);
  });

  test('keeps the cashier who served the customer, for a later reprint', () async {
    serverSales = [
      saleJson(id: 's1', timestamp: '2026-08-01T10:00:00Z', attendedBy: 'Grace Phiri'),
    ];

    final result = await onlineRepo().history();

    // Reprinting must not stamp whoever happens to be signed in today onto a
    // sale someone else rang up — that is a false record on a document the
    // customer keeps.
    expect(result.sales.single.attendedBy, 'Grace Phiri');
  });

  test('does not let the server erase a payment still in the sync queue', () async {
    // Taken at this till and not yet pushed: the server's copy is older and
    // shows the invoice as unpaid. Overwriting would invite the cashier to
    // take the same money twice.
    await db.insertSale(SalesCompanion.insert(
      transactionId: 'inv-1',
      timestamp: '2026-08-01T10:00:00Z',
      payloadJson: jsonEncode(saleJson(
        id: 'inv-1',
        timestamp: '2026-08-01T10:00:00Z',
        total: 200,
        amountPaid: 200,
        status: 'paid',
      )),
      total: 200,
      customerName: const Value(null),
    ));
    serverSales = [
      saleJson(id: 'inv-1', timestamp: '2026-08-01T10:00:00Z', total: 200, amountPaid: 0, status: 'unpaid'),
    ];

    final result = await onlineRepo().history();

    final sale = result.sales.firstWhere((s) => s.transactionId == 'inv-1');
    expect(sale.amountPaid, 200);
    expect(sale.paymentStatus, 'paid');
  });

  group('Sale.attendedBy', () {
    test('round-trips through the payload the cache stores', () {
      final sale = Sale(
        transactionId: 't1',
        timestamp: '2026-08-01T10:00:00Z',
        cart: [],
        subtotal: 10,
        tax: 0,
        discount: 0,
        total: 10,
        amountPaid: 10,
        paymentStatus: 'paid',
        attendedBy: 'Grace Phiri',
      );
      expect(sale.toJson()['attendedBy'], 'Grace Phiri');
    });

    test('is left out entirely when unknown, so a new sale POSTs as before', () {
      final sale = Sale(
        transactionId: 't1',
        timestamp: '2026-08-01T10:00:00Z',
        cart: [],
        subtotal: 10,
        tax: 0,
        discount: 0,
        total: 10,
        amountPaid: 10,
        paymentStatus: 'paid',
      );
      // The server stamps this itself from the authenticated user; sending an
      // empty one would be claiming something the till does not know.
      expect(sale.toJson().containsKey('attendedBy'), isFalse);
    });
  });
}
