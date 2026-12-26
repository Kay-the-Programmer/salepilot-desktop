import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';
import 'package:salepilot_desktop/features/pos/widgets/exchange_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/return_dialogs.dart';

/// What the cashier reads on a return has to be what is refunded.
void main() {
  // Three were sold and one has already come back.
  final sale = Sale(
    transactionId: 'SALE-1787044297768-i5f0wxz',
    timestamp: '2026-12-26T10:00:00Z',
    cart: [
      CartItem(productId: 'p1', name: 'Sugar', sku: 'S1', price: 10, quantity: 3, stock: 9, returnedQuantity: 1),
    ],
    subtotal: 30,
    tax: 0,
    discount: 0,
    total: 20,
    originalTotal: 30,
    totalRefunded: 10,
    amountPaid: 30,
    paymentStatus: 'paid',
  );
  final settings = StoreSettings(currencySymbol: 'K');

  Future<void> show(WidgetTester tester, Widget dialog) => tester.pumpWidget(
        ProviderScope(child: MaterialApp(home: Scaffold(body: dialog))),
      );

  String quantity(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets('ticking a line fills in what is left to return', (tester) async {
    await show(tester, ReturnFormDialog(sale: sale, settings: settings));
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    expect(quantity(tester), '2');
    expect(find.text('Refund K20.00'), findsOneWidget);
    expect(find.text('Put back in stock'), findsOneWidget);
  });

  testWidgets('typing more than was sold falls back to what is left', (tester) async {
    await show(tester, ReturnFormDialog(sale: sale, settings: settings));
    await tester.enterText(find.byType(TextField), '9');
    await tester.pump();
    expect(quantity(tester), '2');
    expect(find.text('Refund K20.00'), findsOneWidget);
  });

  testWidgets('the receipt number is the one printed on the slip', (tester) async {
    await show(tester, ReturnFormDialog(sale: sale, settings: settings));
    expect(find.textContaining('I5F0WXZ'), findsOneWidget);
    expect(find.textContaining('SALE-178'), findsNothing);
  });

  group('how a refund can be given back', () {
    Sale sold({double paid = 30, String? customerId = 'c1'}) => Sale(
          transactionId: 'S1',
          timestamp: '2026-12-26T10:00:00Z',
          cart: const [],
          subtotal: 30,
          tax: 0,
          discount: 0,
          total: 30,
          amountPaid: paid,
          paymentStatus: paid >= 30 ? 'paid' : 'unpaid',
          customerId: customerId,
        );
    final credit = StoreSettings(enableStoreCredit: true);

    test('store credit needs the shop to give it and a customer to hold it', () {
      expect(refundMethodsFor(sold(), credit), ['CASH', 'AIRTEL', 'MTN', 'store_credit']);
      expect(refundMethodsFor(sold(), StoreSettings()), ['CASH', 'AIRTEL', 'MTN']);
      expect(refundMethodsFor(sold(customerId: null), credit), ['CASH', 'AIRTEL', 'MTN']);
    });

    test('goods nobody has paid for come off what they owe', () {
      expect(refundMethodsFor(sold(paid: 0), StoreSettings()).first, 'on_account');
      expect(refundMethodsFor(sold(paid: 10), StoreSettings()), ['CASH', 'AIRTEL', 'MTN', 'on_account']);
    });
  });

  testWidgets('an exchange cannot take back goods already returned', (tester) async {
    await show(tester, ExchangeDialog(sale: sale, settings: settings));
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byTooltip('One more'), warnIfMissed: false);
      await tester.pump();
    }
    expect(find.text('K20.00'), findsOneWidget);
  });
}
