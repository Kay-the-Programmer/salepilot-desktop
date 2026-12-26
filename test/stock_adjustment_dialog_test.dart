import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/models/product.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';
import 'package:salepilot_desktop/features/inventory/widgets/stock_adjustment_dialog.dart';

/// The books file a stock change by its exact reason, so the reasons offered
/// here have to be the ones the server knows.
void main() {
  testWidgets('a reason must be chosen, and it decides which way stock goes', (tester) async {
    tester.view.physicalSize = const Size(1366, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final product = Product(
      id: 'p1', name: 'Sugar', sku: 'S1', price: 10, stock: 10, status: 'active', unitOfMeasure: 'unit',
    );
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: Scaffold(body: StockAdjustmentDialog(product: product, settings: StoreSettings()))),
    ));
    await tester.tap(find.text('Add or take away'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '3');
    await tester.pump();
    FilledButton save() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'));
    expect(save().onPressed, isNull);

    await tester.tap(find.text('Own use'));
    await tester.pump();
    expect(find.textContaining('Stock will be 7'), findsOneWidget);
    expect(save().onPressed, isNotNull);

    await tester.tap(find.text('Delivery'));
    await tester.pump();
    expect(find.textContaining('Stock will be 13'), findsOneWidget);
  });
}
