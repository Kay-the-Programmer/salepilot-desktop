import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:salepilot_desktop/data/models/customer.dart';
import 'package:salepilot_desktop/data/models/product.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';
import 'package:salepilot_desktop/features/pos/cart_controller.dart';
import 'package:salepilot_desktop/features/pos/widgets/checkout_panel.dart';

/// Charging a basket to a customer's account is ONE action made of two steps:
/// choose who is being billed, then confirm the charge. These tests hold that
/// line — the steps run together, and backing out of either undoes the whole
/// thing rather than leaving the cart quietly changed.
void main() {
  final acme = Customer(id: 'c1', name: 'Acme Ltd');

  Product product() => Product(
        id: 'p1',
        name: 'Test Product',
        sku: 'SKU-1',
        price: 40,
        stock: 10,
        status: 'active',
        unitOfMeasure: 'unit',
      );

  /// Pumps the panel and reports how many times the confirmation step ran.
  Future<(ProviderContainer, List<int>)> pump(
    WidgetTester tester, {
    required bool invoiceSucceeds,
    Customer? preselected,
  }) async {
    tester.view.physicalSize = const Size(520, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(cartProvider.notifier).addProduct(product());
    if (preselected != null) container.read(cartProvider.notifier).setCustomer(preselected);

    final confirmCalls = <int>[];

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: CheckoutPanel(
                  settings: StoreSettings(),
                  customers: [acme],
                  busy: false,
                  onHold: () {},
                  onCharge: () {},
                  onInvoice: () async {
                    confirmCalls.add(1);
                    return invoiceSucceeds;
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (container, confirmCalls);
  }

  Finder invoiceButton() => find.byIcon(Symbols.receipt_long_rounded);

  testWidgets('picking a customer runs straight on to the confirmation', (tester) async {
    // The bug: choosing a customer only set them on the cart and stopped, so
    // the cashier was dropped back at the till with no confirmation in sight
    // and had to press the same button a second time.
    final (container, confirmCalls) = await pump(tester, invoiceSucceeds: true);

    await tester.tap(invoiceButton());
    await tester.pumpAndSettle();

    await tester.tap(find.text('Acme Ltd'));
    await tester.pumpAndSettle();

    expect(confirmCalls, hasLength(1), reason: 'one press should reach the confirmation');
    expect(container.read(cartProvider).customer?.id, 'c1');
  });

  testWidgets('cancelling the confirmation takes the customer back off the cart', (tester) async {
    // "Cancel" has to cancel the ACTION, not just close the dialog. The customer
    // was attached solely to raise this invoice, so abandoning it must leave the
    // cart as it was found.
    final (container, confirmCalls) = await pump(tester, invoiceSucceeds: false);

    await tester.tap(invoiceButton());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Acme Ltd'));
    await tester.pumpAndSettle();

    expect(confirmCalls, hasLength(1));
    expect(container.read(cartProvider).customer, isNull,
        reason: 'the cart must not be left carrying a customer from a cancelled invoice');
  });

  testWidgets('dismissing the customer picker never reaches the confirmation', (tester) async {
    final (container, confirmCalls) = await pump(tester, invoiceSucceeds: true);

    await tester.tap(invoiceButton());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(confirmCalls, isEmpty);
    expect(container.read(cartProvider).customer, isNull);
  });

  testWidgets('a customer chosen earlier survives a cancelled invoice', (tester) async {
    // They were attached deliberately, for the sale itself — not by this flow —
    // so cancelling the invoice is not licence to drop them.
    final (container, confirmCalls) = await pump(
      tester,
      invoiceSucceeds: false,
      preselected: acme,
    );

    await tester.tap(invoiceButton());
    await tester.pumpAndSettle();

    // No picker: the customer is already known, so it goes straight to confirm.
    expect(confirmCalls, hasLength(1));
    expect(container.read(cartProvider).customer?.id, 'c1');
  });
}
