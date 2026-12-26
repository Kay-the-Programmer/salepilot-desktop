import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/repositories/sales_repository.dart';
import 'package:salepilot_desktop/features/sales/sales_history_screen.dart';

/// What the cashier actually sees. The list is only useful if the row carries
/// the three things someone at the counter is holding or asking for — the code
/// on the customer's paper, the amount, and a way to print it again.
void main() {
  CartItem item(String name, {double price = 10, double quantity = 1}) => CartItem(
        productId: name,
        name: name,
        sku: name,
        price: price,
        quantity: quantity,
        stock: 100,
      );

  Sale sale({
    required String id,
    String timestamp = '2026-08-01T10:00:00Z',
    double total = 158.90,
    String status = 'paid',
    String? customer,
    String? attendedBy,
    List<CartItem> cart = const [],
  }) =>
      Sale(
        transactionId: id,
        timestamp: timestamp,
        cart: cart,
        subtotal: total,
        tax: 0,
        discount: 0,
        total: total,
        amountPaid: status == 'paid' ? total : 0,
        paymentStatus: status,
        customerName: customer,
        attendedBy: attendedBy,
      );

  Future<void> pump(WidgetTester tester, List<Sale> sales, {bool fromServer = true}) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          salesHistoryProvider.overrideWith(
            (ref) async => SalesHistoryResult(sales: sales, fromServer: fromServer),
          ),
        ],
        child: const MaterialApp(home: SalesHistoryScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('leads with what was bought, not the sale id', (tester) async {
    await pump(tester, [
      sale(id: 'SALE-1787044297768-i5f0wxz', cart: [
        item('Sugar 1kg', price: 34.50, quantity: 2),
        item('Cooking Oil 2L', price: 89.90),
      ]),
    ]);

    // The headline is the bag, because a customer without their receipt
    // describes the sale by its contents.
    expect(find.text('Cooking Oil 2L, 2x Sugar 1kg'), findsOneWidget);
    expect(find.textContaining('158.90'), findsOneWidget);
    // Reprinting is the reason for the screen, so it is on the row itself.
    expect(find.byIcon(Symbols.print_rounded), findsOneWidget);
  });

  testWidgets('keeps the receipt code, demoted to the detail line', (tester) async {
    await pump(tester, [
      sale(id: 'SALE-1787044297768-i5f0wxz', cart: [item('Bread')]),
    ]);

    // Still there — it is what matches the paper a customer hands over.
    expect(find.textContaining('68-I5F0WXZ'), findsOneWidget);
    expect(find.text('Bread'), findsOneWidget);
  });

  testWidgets('falls back to the code when a sale has no items to show', (tester) async {
    // A freeform Hustle-mode amount, or a sale fetched without its cart. A bare
    // identifier beats a blank row.
    await pump(tester, [sale(id: 'SALE-1787044297768-i5f0wxz')]);

    expect(find.text('68-I5F0WXZ'), findsOneWidget);
  });

  testWidgets('names the customer on the sale', (tester) async {
    await pump(tester, [sale(id: 'a-1', customer: 'Mwansa', cart: [item('Bread')])]);

    expect(find.textContaining('Mwansa'), findsOneWidget);
  });

  testWidgets('groups the list by day so rows only carry a clock time', (tester) async {
    final now = DateTime.now();
    await pump(tester, [
      sale(id: 'a-1', timestamp: now.toUtc().toIso8601String(), cart: [item('Bread')]),
      sale(
        id: 'a-2',
        timestamp: now.subtract(const Duration(days: 1)).toUtc().toIso8601String(),
        cart: [item('Milk')],
      ),
    ]);

    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
  });

  testWidgets('marks an unpaid sale, which is not the same as a receipt', (tester) async {
    await pump(tester, [sale(id: 'a-1', status: 'unpaid')]);

    expect(find.text('Unpaid'), findsOneWidget);
  });

  testWidgets('searching by receipt code narrows to that sale', (tester) async {
    await pump(tester, [
      sale(id: 'SALE-1787044297768-i5f0wxz'),
      sale(id: 'SALE-1787999123456-q7zk4mp'),
    ]);
    expect(find.byIcon(Symbols.print_rounded), findsNWidgets(2));

    await tester.enterText(find.byType(TextField), 'q7zk4mp');
    await tester.pumpAndSettle();

    expect(find.text('56-Q7ZK4MP'), findsOneWidget);
    expect(find.text('68-I5F0WXZ'), findsNothing);
  });

  testWidgets('searching by an item finds the sale it was sold on', (tester) async {
    // The case the whole change is for: the customer has no receipt and says
    // what they bought.
    await pump(tester, [
      sale(id: 'a-1', cart: [item('Cooking Oil 2L')]),
      sale(id: 'a-2', cart: [item('Bread')]),
    ]);

    await tester.enterText(find.byType(TextField), 'oil');
    await tester.pumpAndSettle();

    expect(find.text('Cooking Oil 2L'), findsOneWidget);
    expect(find.text('Bread'), findsNothing);
  });

  testWidgets('says when it is only showing this till, rather than implying all', (tester) async {
    await pump(tester, [sale(id: 'a-1')], fromServer: false);

    expect(find.textContaining('Offline'), findsOneWidget);
  });

  testWidgets('an empty till explains itself instead of showing a blank page', (tester) async {
    await pump(tester, const []);

    expect(find.text('No sales yet'), findsOneWidget);
  });
}
