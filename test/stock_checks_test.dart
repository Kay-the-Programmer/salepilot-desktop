// The web's `productChecks.test.ts` and `costEntry.test.ts`, against the
// Flutter port. The same file runs in both apps.
import 'package:salepilot_desktop/core/stock/cost_entry.dart';
import 'package:salepilot_desktop/core/stock/product_checks.dart';
import 'package:flutter_test/flutter_test.dart';

String money(num n) => 'K${plainNumber((n * 100).round() / 100)}';

CheckItem item({
  String id = 'p1',
  String name = 'Mosi Lager 375ml',
  String sku = 'S1',
  String barcode = '',
  double price = 15,
  double cost = 10,
  double stock = 20,
  bool kg = false,
  ItemKind kind = ItemKind.stock,
  bool archived = false,
  String? group,
  double perCrate = 0,
}) => CheckItem(
  id: id,
  name: name,
  sku: sku,
  barcode: barcode,
  price: price,
  cost: cost,
  stock: stock,
  kg: kg,
  kind: kind,
  archived: archived,
  variantGroupId: group,
  perCrate: perCrate,
);

List<String> ids(List<Check> cs) => [
  for (final c in cs) '${c.level.name}:${c.id}',
];
List<Check> check(
  CheckItem p, [
  List<CheckItem> products = const [],
  CheckItem? before,
]) => checkProduct(p, money: money, products: products, before: before);

/// A product being added: no id yet, and a SKU of its own.
CheckItem draft({
  String name = 'Mosi Lager 375ml',
  String sku = 'NEW',
  String barcode = '',
  double stock = 20,
  bool kg = false,
  String? group,
}) => item(
  id: '',
  name: name,
  sku: sku,
  barcode: barcode,
  stock: stock,
  kg: kg,
  group: group,
);

void main() {
  group('the cost of one', () {
    test('is the crate divided by what is in it', () {
      expect(unitCostOf('200', '24'), 8.3333);
      expect(unitCostOf(240, 24), 10);
      expect(unitCostOf('200,50', '2'), 100.25);
    });
    test('waits until both numbers make sense', () {
      expect(unitCostOf('200', ''), 0);
      expect(unitCostOf('', '24'), 0);
      expect(unitCostOf('200', '1'), 0);
    });
    test('spots a crate price typed as the cost of one', () {
      expect(costsTooMuch(200, 15), isTrue);
      expect(costsTooMuch(10, 15), isFalse);
      expect(costsTooMuch(15, 15), isFalse);
      expect(costsTooMuch(200, 0), isFalse);
    });
    test('only shows a crate price that still explains the cost', () {
      bool came(num crate, num cost) =>
          costCameFromCrate(cratePrice: crate, perCrate: 24, cost: cost);
      expect(came(200, 8.33), isTrue);
      expect(came(200, 11), isFalse);
      expect(came(0, 11), isFalse);
    });
    test('says what is missing from a half-filled crate', () {
      expect(crateProblem('200', ''), contains('how many'));
      expect(crateProblem('', '24'), contains('price of the whole crate'));
      expect(crateProblem('', ''), isNull);
      expect(crateProblem('200', '24'), isNull);
    });
  });

  group('the same item under another name', () {
    test('sees through spacing, case, accents and word order', () {
      expect(
        compareNames('Coca Cola 500ml', 'cocacola 500 ML'),
        NameMatch.same,
      );
      expect(compareNames('Rice White 5kg', 'white rice 5 kg'), NameMatch.same);
      expect(compareNames('Café', 'cafe'), NameMatch.same);
    });
    test('notices one wrong letter in a long word', () {
      expect(
        compareNames('Colgate Toothpaste', 'Colgate Toothpast'),
        NameMatch.close,
      );
    });
    test('keeps real differences apart', () {
      expect(compareNames('Coke 300ml', 'Coke 500ml'), isNull);
      expect(compareNames('Coke 1.5l', 'Coke 15l'), isNull);
      expect(compareNames('Shirt M', 'Shirt L'), isNull);
      expect(compareNames('Fanta', 'Fanta Orange'), isNull);
      expect(compareNames('', ''), isNull);
    });
  });

  group('price against cost', () {
    test('says nothing about a normal price', () {
      expect(checkPrice(item(), money), isEmpty);
    });
    test('asks about a loss, and offers the crate', () {
      final c = checkPrice(item(cost: 200), money).single;
      expect(ids([c]), ['ask:loss']);
      expect(c.fixes.single.kind, FixKind.crate);
    });
    test('does not offer a crate for weighed goods', () {
      expect(
        checkPrice(item(cost: 200, kg: true), money).single.fixes,
        isEmpty,
      );
    });
    test('spots an extra zero and offers the likely price', () {
      final c = checkPrice(item(price: 150), money).single;
      expect(c.id, 'extra-zero');
      expect(c.fixes.single.value, 15);
    });
    test('lets a dish sell for many times its ingredients', () {
      final dish = item(price: 150, kind: ItemKind.madeToOrder);
      expect(checkPrice(dish, money), isEmpty);
    });
    test('asks about a price that jumps in one edit', () {
      expect(ids(checkPrice(item(price: 60), money, item())), [
        'ask:price-jump',
      ]);
      expect(checkPrice(item(price: 17), money, item()), isEmpty);
    });
    test('only mentions an old loss when neither figure was touched', () {
      final old = item(cost: 200);
      expect(ids(checkPrice(old, money, old)), ['tip:loss']);
    });
    test('asks again once a number changes', () {
      expect(
        checkPrice(item(cost: 200), money).single.key,
        isNot(checkPrice(item(cost: 201), money).single.key),
      );
    });
    test('leaves ingredients alone: they have no price', () {
      final flour = item(price: 0, kind: ItemKind.ingredient);
      expect(checkPrice(flour, money), isEmpty);
    });
    test('does not question a correction, but does a new slip', () {
      final wrong = item(cost: 240);
      expect(checkPrice(wrong.copyWith(cost: 10), money, wrong), isEmpty);
      expect(checkPrice(wrong.copyWith(price: 300), money, wrong), isEmpty);
      expect(ids(checkPrice(item(price: 95), money, item())), [
        'ask:price-jump',
      ]);
    });
  });

  group('a new product', () {
    test('is quiet when nothing is wrong', () {
      expect(check(draft(), [item(id: 'x', name: 'Bread')]), isEmpty);
    });
    test('stops a barcode that belongs to another product', () {
      final c = check(draft(name: 'Beer', barcode: '600 123'), [
        item(id: 'x', barcode: '600123'),
      ]).single;
      expect(ids([c]), ['stop:barcode-taken']);
      expect(c.fixes.single.productId, 'x');
    });
    test('asks about a second product with the same name', () {
      expect(ids(check(draft(name: 'mosi lager 375 ml'), [item(id: 'x')])), [
        'ask:same-name',
      ]);
    });
    test('does not mistake sizes of one product for copies', () {
      expect(check(draft(group: 'g'), [item(id: 'x', group: 'g')]), isEmpty);
    });
    test('moves a barcode typed as the stock count', () {
      final c = check(draft(stock: 6001234567890)).single;
      expect(c.fixes.single.kind, FixKind.stockToBarcode);
    });
    test('will not have half a bottle, but will have half a kilo', () {
      expect(ids(check(draft(stock: 2.5))), ['stop:stock-fraction']);
      expect(check(draft(stock: 2.5, kg: true)), isEmpty);
    });
    test('stops a SKU in use', () {
      expect(ids(check(draft(name: 'Soap', sku: 's1'), [item(id: 'x')])), [
        'stop:sku-taken',
      ]);
    });
  });

  group('editing a product', () {
    test('does not compare it with itself', () {
      expect(check(item(), [item()], item()), isEmpty);
    });
    test('does not nag about a name that was already there', () {
      expect(
        check(item(), [item(), item(id: 'x', sku: 'S2')], item()),
        isEmpty,
      );
    });
    test('ignores stock, which moves elsewhere', () {
      final odd = item(stock: 2.5);
      expect(check(odd, [odd], odd), isEmpty);
    });
  });

  group('moving stock', () {
    List<Check> move({
      CheckItem? of,
      StockDirection direction = StockDirection.inward,
      String reason = reasonDelivery,
      double quantity = 24,
      bool byCrate = false,
      double? outstanding,
    }) => checkStockMove(
      item: of ?? item(),
      direction: direction,
      reason: reason,
      quantity: quantity,
      money: money,
      byCrate: byCrate,
      outstanding: outstanding,
    );
    List<Check> counted(double quantity, [CheckItem? of]) => move(
      of: of,
      direction: StockDirection.count,
      reason: reasonCount,
      quantity: quantity,
    );

    test('is quiet for an ordinary delivery', () => expect(move(), isEmpty));
    test('will not take out more than there is', () {
      final c = move(
        direction: StockDirection.outward,
        reason: reasonDamaged,
        quantity: 25,
      ).single;
      expect(c.level, CheckLevel.stop);
      expect(c.fixes.map((f) => (f.kind, f.value)), [
        (FixKind.quantity, 20.0),
        (FixKind.countInstead, 0.0),
      ]);
    });
    test('offers nothing to take out when there is none', () {
      final c = move(
        of: item(stock: 0),
        direction: StockDirection.outward,
        quantity: 1,
      ).single;
      expect(c.fixes, hasLength(1));
    });
    test('stops a delivery bigger than its order', () {
      expect(ids(move(outstanding: 12)), ['stop:over-order']);
    });
    test('wonders whether 5 meant 5 crates', () {
      final beer = item(perCrate: 24);
      final fix = move(of: beer, quantity: 5).single.fixes.single;
      expect(fix.label, '5 crates = 120');
      expect((fix.kind, fix.value), (FixKind.crates, 5.0));
      expect(move(of: beer, quantity: 120, byCrate: true), isEmpty);
    });
    test('asks about a delivery far beyond the usual', () {
      expect(move(quantity: 2400).single.fixes.single.value, 240);
    });
    test('asks before a count wipes out a lot, and says its worth', () {
      final c = counted(2).single;
      expect(c.level, CheckLevel.ask);
      expect(c.text, contains('18 are missing, worth K180'));
      expect(counted(18), isEmpty);
    });
    test('expects a kitchen count to come out lower', () {
      expect(counted(2, item(kind: ItemKind.ingredient)), isEmpty);
    });
    test('suggests a delivery when a count comes out higher', () {
      expect(ids(counted(23)), ['tip:count-rise']);
      expect(ids(counted(90)), ['ask:count-rise']);
    });
    test('works out the stock the way the server does', () {
      double after(StockDirection d, double? q, {bool kg = false}) =>
          stockAfter(current: 4, quantity: q, direction: d, kg: kg);
      expect(after(StockDirection.inward, 6), 10);
      expect(after(StockDirection.outward, 6), 0);
      expect(after(StockDirection.count, 0), 0);
      expect(after(StockDirection.count, null), 4);
      expect(after(StockDirection.inward, 0.125, kg: true), 4.13);
    });
  });

  group('what the list flags', () {
    test('gives each product its worst problem', () {
      final issues = productIssues([
        item(id: 'ok'),
        item(id: 'loss', name: 'A', cost: 99),
        item(id: 'nocost', name: 'B', cost: 0),
        item(id: 'noprice', name: 'C', price: 0),
        item(id: 'gone', name: 'D', price: 0, archived: true),
      ], money);
      expect(issues.map((k, v) => MapEntry(k, v.id)), {
        'loss': IssueId.loss,
        'nocost': IssueId.noCost,
        'noprice': IssueId.noPrice,
      });
    });
    test('flags both copies until told they are different', () {
      final two = [item(id: 'a'), item(id: 'b')];
      final issues = productIssues(two, money);
      expect(issues, hasLength(2));
      final ok = {for (final i in issues.values) i.dismissKey!};
      expect(productIssues(two, money, ok), isEmpty);
    });
    test('does not count a dish', () {
      final dish = item(stock: -2, kind: ItemKind.madeToOrder);
      expect(productIssues([dish], money), isEmpty);
    });
    test('remembers "it is right" for a loss until a figure changes', () {
      final sale = item(price: 8);
      final ok = {okKey(IssueId.loss, sale)};
      expect(productIssues([sale], money, ok), isEmpty);
      expect(productIssues([sale.copyWith(price: 7)], money, ok), hasLength(1));
    });
  });

  group('going through them one by one', () {
    final issues = productIssues([
      item(id: 'nocost', name: 'B', cost: 0),
      item(id: 'noprice', name: 'C', price: 0),
      item(id: 'loss', name: 'A', cost: 99),
      item(id: 'minus', name: 'E', stock: -3),
      item(id: 'x', name: 'Same'),
      item(id: 'y', name: 'same'),
    ], money);
    test('takes the worst first, and a pair once', () {
      expect(fixQueue(issues), ['loss', 'x', 'minus', 'noprice', 'nocost']);
    });
    test('starts at the one that was tapped', () {
      expect(fixQueue(issues, startAt: 'nocost').first, 'nocost');
      final pair = fixQueue(issues, startAt: 'y');
      expect(pair.where((id) => id == 'x' || id == 'y'), ['y']);
    });
    test('leaves what was skipped until last', () {
      expect(fixQueue(issues, later: {issues['loss']!.key}).last, 'loss');
    });
  });
}
