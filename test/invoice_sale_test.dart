import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/repositories/products_repository.dart';
import 'package:salepilot_desktop/data/repositories/sales_repository.dart';

/// Charging to a customer's account: goods go out now, money comes later.
/// The payload the till sends is what the server turns into a receivable, so
/// these lock down its shape.
void main() {
  SalesRepository repo() {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final api = ApiClient(baseUrl: 'http://localhost:0/api', tokenProvider: () async => null);
    return SalesRepository(api: api, db: db, products: ProductsRepository(api: api, db: db));
  }

  CartItem item({double price = 50, double qty = 2}) =>
      CartItem(productId: 'p1', name: 'Sugar 1kg', sku: 'SKU-1', price: price, quantity: qty, stock: 100);

  Sale invoice(SalesRepository r) => r.buildSale(
        cart: [item()],
        subtotal: 100,
        tax: 0,
        discount: 0,
        total: 100,
        amountPaid: 0,
        paymentStatus: 'unpaid',
        customerId: 'cust-1',
        customerName: 'Mary Banda',
        dueDate: DateTime.utc(2026, 9, 13).toIso8601String(),
      );

  test('an invoiced sale is unpaid, with nothing tendered', () {
    final sale = invoice(repo());
    expect(sale.paymentStatus, 'unpaid');
    expect(sale.amountPaid, 0);
    // No payment row: nothing was handed over. Recording the payment later is
    // what closes the invoice.
    expect(sale.payments, isEmpty);
    expect(sale.cashReceived, isNull);
    expect(sale.changeDue, isNull);
  });

  test('it is billed to a named customer and carries a due date', () {
    final sale = invoice(repo());
    expect(sale.customerId, 'cust-1');
    expect(sale.customerName, 'Mary Banda');
    expect(sale.dueDate, isNotNull);
    expect(DateTime.parse(sale.dueDate!).isAfter(DateTime.utc(2026, 9, 12)), isTrue);
  });

  test('the payload the server receives carries dueDate and the unpaid status', () {
    final json = invoice(repo()).toJson();
    expect(json['paymentStatus'], 'unpaid');
    expect(json['amountPaid'], 0);
    expect(json['dueDate'], isNotNull);
    expect(json['customerId'], 'cust-1');
    expect((json['payments'] as List), isEmpty);
    // The receivable the server books is total - amountPaid.
    expect(json['total'] as double, 100);
  });

  test('a normal paid sale still sends no due date', () {
    final sale = repo().buildSale(
      cart: [item()],
      subtotal: 100,
      tax: 0,
      discount: 0,
      total: 100,
      amountPaid: 100,
      paymentStatus: 'paid',
    );
    expect(sale.dueDate, isNull);
    expect(sale.toJson().containsKey('dueDate'), isFalse);
  });
}
