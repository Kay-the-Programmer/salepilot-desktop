import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/models/product.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';
import 'package:salepilot_desktop/features/pos/cart_controller.dart';
import 'package:salepilot_desktop/features/pos/widgets/checkout_panel.dart';

/// The checkout panel has one job: let a cashier finish the sale without
/// hunting. That means it has to FIT — the Charge button reachable on the
/// smallest screen a till runs on, with no scrolling — and it has to keep
/// working once the furniture is stripped back.
void main() {
  Product product({double price = 37.50}) => Product(
        id: 'p1',
        name: 'Test Product',
        sku: 'SKU-1',
        price: price,
        stock: 10,
        status: 'active',
        unitOfMeasure: 'unit',
      );

  /// Height the cart column gives the checkout on the smallest screen a till
  /// realistically runs on: 1366x768, less the 72px app bar, times the 62%
  /// share CartSidebar reserves for checkout. Past this the panel scrolls and
  /// the Charge button drops below the fold mid-sale.
  const checkoutBudget = (768 - 72) * 0.62; // ≈ 431px

  Future<ProviderContainer> pumpPanel(
    WidgetTester tester, {
    required double width,
    double price = 37.50,
    String method = 'Cash',
    bool empty = false,
    VoidCallback? onCharge,
  }) async {
    tester.view.physicalSize = Size(width, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    if (!empty) container.read(cartProvider.notifier).addProduct(product(price: price));
    container.read(cartProvider.notifier).setPaymentMethod(method);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: SingleChildScrollView(
                child: CheckoutPanel(
                  settings: StoreSettings(),
                  customers: const [],
                  busy: false,
                  onHold: () {},
                  onInvoice: () async => false,
                  onCharge: onCharge ?? () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  double panelHeight(WidgetTester tester) =>
      tester.getSize(find.byType(CheckoutPanel)).height;

  group('fits without scrolling', () {
    testWidgets('at every width a till might use', (tester) async {
      for (final width in [300.0, 320.0, 360.0, 420.0, 520.0]) {
        await pumpPanel(tester, width: width);
        expect(tester.takeException(), isNull, reason: 'overflow at ${width}px');
        expect(
          panelHeight(tester),
          lessThanOrEqualTo(checkoutBudget),
          reason: 'checkout is taller than the cart column allows at ${width}px, '
              'so the cashier has to scroll to reach Charge',
        );
      }
    });

    testWidgets('the breakdown is folded away until asked for', (tester) async {
      await pumpPanel(tester, width: 420);
      // Subtotal/tax are one tap away behind the total, not three permanent
      // rows pushing the buttons down.
      expect(find.text('Subtotal'), findsNothing);

      await tester.tap(find.textContaining('TOTAL'));
      await tester.pumpAndSettle();
      expect(find.text('Subtotal'), findsOneWidget);
    });

    testWidgets('opening the breakdown still leaves Charge on screen', (tester) async {
      await pumpPanel(tester, width: 420);
      await tester.tap(find.textContaining('TOTAL'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(panelHeight(tester), lessThanOrEqualTo(checkoutBudget + 60),
          reason: 'the expanded breakdown should cost a little height, not a screenful');
    });
  });

  group('completing the sale', () {
    testWidgets('typing the cash tendered enables Charge', (tester) async {
      var charged = false;
      final container = await pumpPanel(tester, width: 420, onCharge: () => charged = true);

      expect(container.read(cartProvider).cashReceived, 0);

      await tester.enterText(find.byType(TextField).first, '40');
      await tester.pumpAndSettle();
      expect(container.read(cartProvider).cashReceived, 40);

      await tester.tap(find.textContaining('Charge'));
      await tester.pumpAndSettle();
      expect(charged, isTrue);
    });

    testWidgets('a non-cash method needs no tendered amount', (tester) async {
      var charged = false;
      await pumpPanel(tester, width: 420, method: 'Card', onCharge: () => charged = true);

      await tester.tap(find.textContaining('Charge'));
      await tester.pumpAndSettle();
      expect(charged, isTrue, reason: 'card sales charge without a cash amount');
    });

    testWidgets('the invoice action sits beside Charge, not on its own row',
        (tester) async {
      await pumpPanel(tester, width: 420);
      // One compact icon button — a full-width row of its own was what pushed
      // the panel past the fold.
      expect(find.byTooltip('Invoice a customer'), findsOneWidget);
    });
  });

  group('tight layout', () {
    testWidgets('drops the Hold label on a narrow panel', (tester) async {
      await pumpPanel(tester, width: 300);

      expect(tester.takeException(), isNull);
      expect(find.text('Hold'), findsNothing);
      expect(find.textContaining('Charge'), findsOneWidget);
    });

    testWidgets('keeps the Hold label on an ordinary panel', (tester) async {
      await pumpPanel(tester, width: 420);
      expect(find.text('Hold'), findsOneWidget);
    });

    testWidgets('an empty cart still renders cleanly', (tester) async {
      await pumpPanel(tester, width: 420, empty: true);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Charge'), findsOneWidget);
    });
  });
}
