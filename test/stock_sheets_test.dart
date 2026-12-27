import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/core/stock/product_checks.dart';
import 'package:salepilot_desktop/features/inventory/checks/product_draft.dart';
import 'package:salepilot_desktop/features/inventory/checks/stock_desk.dart';
import 'package:salepilot_desktop/features/inventory/checks/stock_sheets.dart';

/// The cost and stock sheets, worked the way a shopkeeper would. This file is
/// the same in both Flutter apps, so a change made in one alone shows up.
class _Desk implements StockDesk {
  _Desk(this.items);

  @override
  List<CheckItem> items;
  final sent = <String>[];
  List<OpenOrder> orders = const [];
  PastCosts? past;
  String? refuse;

  void _write(String what) {
    if (refuse != null) throw DeskException(refuse!);
    sent.add(what);
  }

  @override
  String money(num amount) => 'K${amount.toStringAsFixed(2)}';
  @override
  String get currencySymbol => 'K';
  @override
  final okIssues = <String>{};
  @override
  final skippedIssues = <String>{};
  @override
  void accept(Iterable<String> keys) => okIssues.addAll(keys);
  @override
  void skip(String key) => skippedIssues.add(key);

  @override
  Future<bool> save(CheckItem item, MoneyPatch patch) async {
    _write('save ${item.id} ${patch.toJson()}');
    return false;
  }

  @override
  Future<bool> move(
    CheckItem item,
    double change,
    String reason, {
    String? note,
  }) async {
    _write('move ${item.id} $change $reason');
    return false;
  }

  @override
  Future<bool> count(CheckItem item, double counted) async {
    _write('count ${item.id} $counted');
    return false;
  }

  @override
  Future<void> merge(CheckItem keep, CheckItem drop, double? counted) async =>
      _write('merge ${keep.id} ${drop.id} $counted');

  @override
  Future<List<OpenOrder>> openOrders(String productId) async => orders;
  @override
  Future<void> receiveOrder(OpenOrder o, CheckItem i, double q) async =>
      _write('order ${o.id} ${i.id} $q');
  @override
  Future<SuggestedPrice?> priceForCost(double cost, String? category) async =>
      null;
  @override
  Future<PastCosts> pastCosts(String productId) async =>
      past ?? (throw const DeskException('none'));
  @override
  Future<void> fixPastCosts(String id, List<double> costs, double cost) async =>
      _write('past $id $costs $cost');
  @override
  bool get takesNotes => false;
  @override
  void refresh() {}
}

CheckItem _item(
  String id,
  String name, {
  double price = 15,
  double cost = 10,
  double stock = 20,
  double perCrate = 0,
}) => CheckItem(
  id: id,
  name: name,
  price: price,
  cost: cost,
  stock: stock,
  perCrate: perCrate,
);

void main() {
  Future<void> open(
    WidgetTester tester,
    Future<void> Function(BuildContext context) sheet, {
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => sheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.enterText(find.byKey(ValueKey(key)), text);
    await tester.pump();
    // Checks wait for the typing to pause.
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  group('changing stock', () {
    testWidgets('a delivery is the amount that came in', (tester) async {
      final desk = _Desk([_item('a', 'Rice')]);
      await open(tester, (c) => openStockSheet(c, desk, desk.items.single));
      expect(find.text('Type how many'), findsOneWidget);
      await type(tester, 'stock-amount', '24');
      expect(find.textContaining('Now you will have 44.'), findsOneWidget);
      await press(tester, 'Add 24');
      expect(desk.sent, ['move a 24.0 Receiving Stock']);
    });

    testWidgets('crates typed as bottles are put right in one tap', (
      tester,
    ) async {
      final desk = _Desk([_item('a', 'Cola', perCrate: 24)]);
      await open(tester, (c) => openStockSheet(c, desk, desk.items.single));
      await type(tester, 'stock-amount', '3');
      await press(tester, '3 crates = 72');
      await press(tester, 'Add 72');
      expect(desk.sent, ['move a 72.0 Receiving Stock']);
    });

    testWidgets('a loss needs its reason and cannot be more than there is', (
      tester,
    ) async {
      final desk = _Desk([_item('a', 'Rice', stock: 5)]);
      await open(tester, (c) => openStockSheet(c, desk, desk.items.single));
      await press(tester, 'Went out');
      await type(tester, 'stock-amount', '9');
      expect(find.text('Choose what happened'), findsOneWidget);
      await press(tester, 'Damaged or expired');
      expect(find.textContaining('You only have 5'), findsOneWidget);
      await press(tester, 'Check 1 thing first');
      expect(desk.sent, isEmpty);
      await press(tester, 'Take out all 5');
      await press(tester, 'Take out 5');
      expect(desk.sent, ['move a -5.0 Damaged Goods']);
    });

    testWidgets('a count with many missing is asked about, then a total', (
      tester,
    ) async {
      final desk = _Desk([_item('a', 'Rice', stock: 40)]);
      await open(
        tester,
        (c) => openStockSheet(
          c,
          desk,
          desk.items.single,
          direction: StockDirection.count,
        ),
      );
      await type(tester, 'stock-amount', '10');
      expect(find.textContaining('30 are missing'), findsOneWidget);
      await press(tester, 'It’s right');
      await press(tester, 'Set stock to 10');
      expect(desk.sent, ['count a 10.0']);
    });

    testWidgets('goods from an order are received on that order', (
      tester,
    ) async {
      final desk = _Desk([_item('a', 'Rice')])
        ..orders = const [OpenOrder('o1', 'PO-7', 12)];
      await open(tester, (c) => openStockSheet(c, desk, desk.items.single));
      await type(tester, 'stock-amount', '15');
      expect(find.textContaining('Only 12 are left to come'), findsOneWidget);
      await press(tester, 'Receive 12');
      await press(tester, 'Add 12');
      expect(desk.sent, ['order o1 a 12.0']);
    });

    testWidgets('a refused save keeps the sheet and says why', (tester) async {
      final desk = _Desk([_item('a', 'Rice')])..refuse = 'No connection.';
      await open(tester, (c) => openStockSheet(c, desk, desk.items.single));
      await type(tester, 'stock-amount', '2');
      await press(tester, 'Add 2');
      expect(find.text('No connection.'), findsOneWidget);
      expect(find.text('Add 2'), findsOneWidget);
    });
  });

  testWidgets('the cost of one is worked out from the crate, and the sales '
      'made at the wrong cost can follow', (tester) async {
    final desk = _Desk([_item('a', 'Cola', price: 15, cost: 240)])
      ..past = PastCosts(
        name: 'Cola',
        price: 15,
        currentCost: 10,
        groups: const [
          PastCostGroup(cost: 240, units: 4, sales: 2, revenue: 60),
        ],
      );
    await open(tester, (c) => openCostSheet(c, desk, desk.items.single));
    expect(find.textContaining('You would lose'), findsOneWidget);
    await press(tester, 'K240.00 is for a whole crate');
    await type(tester, 'per-crate', '24');
    expect(find.text('So one costs you K10.00.'), findsOneWidget);
    await press(tester, 'Save');
    expect(desk.sent, [
      'save a {costPrice: 10.0, cartonPrice: 240.0, unitsPerCarton: 24}',
    ]);
    expect(find.text('Fix past sales too?'), findsOneWidget);
    await press(tester, 'Yes, fix past sales');
    expect(desk.sent.last, 'past a [240.0] 10.0');
  });

  testWidgets('the run goes from one mistake to the next', (tester) async {
    final desk = _Desk([
      _item('ok', 'Bread'),
      _item('below', 'Milk', stock: -4),
      _item('loss', 'Cola', price: 15, cost: 240),
      _item('t1', 'Sugar 1kg', stock: 6),
      _item('t2', '1 kg Sugar', stock: 3),
      _item('none', 'Salt', cost: 0),
    ]);
    await open(tester, (c) => openFixRun(c, desk));
    // Worst first.
    expect(find.text('1 of 4'), findsOneWidget);
    await press(tester, 'K240.00 is for a whole crate');
    await type(tester, 'per-crate', '24');
    await press(tester, 'Save and next');

    expect(find.text('Entered twice'), findsOneWidget);
    await press(tester, 'Sugar 1kg');
    expect(find.text('6 on one and 3 on the other.'), findsOneWidget);
    await press(tester, 'Keep this one');

    await type(tester, 'shelf-count', '7');
    await press(tester, 'Save and next');
    expect(desk.sent.skip(1), ['merge t1 t2 9.0', 'count below 7.0']);

    await press(tester, 'Skip for now');
    expect(find.text('3 sorted out, 1 left'), findsOneWidget);
    expect(desk.skippedIssues, {'none:noCost'});
    await press(tester, 'Continue later');
    expect(find.text('That is all for now'), findsNothing);
  });

  testWidgets('typed but not saved is asked about before leaving', (
    tester,
  ) async {
    final desk = _Desk([_item('below', 'Milk', stock: -4)]);
    await open(tester, (c) => openFixRun(c, desk));
    await type(tester, 'shelf-count', '7');
    await press(tester, 'Cancel');
    expect(find.text('Leave this one as it was?'), findsOneWidget);
    await press(tester, 'Go back');
    expect(find.byKey(const ValueKey('shelf-count')), findsOneWidget);
    expect(desk.sent, isEmpty);
  });

  test('a form nobody touched sends the figures back exactly as they were', () {
    final texts = List.generate(3, (_) => TextEditingController());
    final draft = ProductDraft(
      name: texts[0],
      sku: texts[1],
      barcode: texts[2],
      before: _item('a', 'Cola', price: 15.33333, cost: 10.123456),
    );
    expect(draft.priceValue, 15.33333);
    expect(draft.costValue, 10.123456);
    expect(draft.costPatch, isNull);
    draft.cost.cost.text = '11';
    expect(draft.costPatch!.toJson(), {'costPrice': 11.0});
    draft.cost
      ..byCrate = true
      ..crate.text = '240'
      ..per.text = '24';
    draft.crates.text = '2';
    draft.loose.text = '5';
    expect(draft.openingStock, 53);
  });
}
