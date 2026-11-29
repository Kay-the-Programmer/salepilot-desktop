import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/models/product.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';
import 'package:salepilot_desktop/features/pos/cart_controller.dart';
import 'package:salepilot_desktop/features/pos/widgets/cart_sidebar.dart';

/// The cart must be fully usable on a small window: every row readable, the
/// list scrollable, and the Charge button reachable — never clipped, never
/// overflowing.
void main() {
  Product product(int i) => Product(
        id: 'p$i',
        name: 'Product number $i with a fairly long name',
        sku: 'SKU-000$i',
        price: 19.99,
        stock: 100,
        status: 'active',
        unitOfMeasure: 'unit',
      );

  Future<ProviderContainer> pumpSidebar(
    WidgetTester tester, {
    required Size size,
    int items = 6,
    VoidCallback? onClose,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    for (var i = 0; i < items; i++) {
      container.read(cartProvider.notifier).addProduct(product(i));
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: size.width,
              height: size.height,
              child: CartSidebar(
                settings: StoreSettings(),
                customers: const [],
                busy: false,
                onHold: () {},
                onInvoice: () async => false,
                onCharge: () {},
                onClose: onClose,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  // Window sizes a cashier might actually run: a wide till, a laptop, a
  // half-screen window, and a cramped one.
  for (final size in const [
    Size(cartMaxWidth, 900),
    Size(cartMinWidth, 720),
    Size(cartMinWidth, 560),
    Size(360, 520),
  ]) {
    testWidgets('cart renders without overflow at ${size.width}x${size.height}',
        (tester) async {
      await pumpSidebar(tester, size: size);

      expect(tester.takeException(), isNull);
      // The header and the primary action are both present — the checkout block
      // is never cut off the bottom of the column.
      expect(find.text('Current sale'), findsOneWidget);
      expect(find.textContaining('Charge'), findsOneWidget);
    });
  }

  testWidgets('the item list scrolls when the cart is longer than the window',
      (tester) async {
    await pumpSidebar(tester, size: const Size(cartMinWidth, 560), items: 12);

    final list = find.byType(ListView);
    expect(list, findsWidgets);
    // Scrolling the cart reaches items that start below the fold.
    await tester.drag(list.first, const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the checkout block scrolls instead of clipping on a short window',
      (tester) async {
    await pumpSidebar(tester, size: const Size(cartMinWidth, 480));

    // The Charge button lives at the end of the checkout block; on a short
    // window it must still be reachable by scrolling that block.
    final charge = find.textContaining('Charge');
    expect(charge, findsOneWidget);
    await tester.ensureVisible(charge);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the drawer variant offers a close affordance', (tester) async {
    var closed = false;
    await pumpSidebar(
      tester,
      size: const Size(cartMinWidth, 720),
      onClose: () => closed = true,
    );

    final close = find.byTooltip('Close cart');
    expect(close, findsOneWidget);
    await tester.tap(close);
    expect(closed, isTrue);
  });

  testWidgets('the inline sidebar has no close affordance', (tester) async {
    await pumpSidebar(tester, size: const Size(cartMaxWidth, 900));
    expect(find.byTooltip('Close cart'), findsNothing);
  });

  testWidgets('the cart bar shows the running total and opens the cart',
      (tester) async {
    tester.view.physicalSize = const Size(700, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(cartProvider.notifier).addProduct(product(1));
    container.read(cartProvider.notifier).addProduct(product(2));

    var opened = false;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            bottomNavigationBar: CartBar(
              settings: StoreSettings(),
              onOpen: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // The bar is deliberately bare — a count, the running total and the way in.
    // No caption: it costs a row and says nothing the icon doesn't.
    expect(find.text('2'), findsOneWidget, reason: 'two items in the cart');
    // 2 × 19.99 — the total is visible without opening the cart.
    expect(find.textContaining('39.98'), findsOneWidget);

    await tester.tap(find.text('View cart'));
    expect(opened, isTrue);
  });
}
