import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/core/tax/tax_engine.dart';
import 'package:salepilot_desktop/core/tax/tax_label.dart';
import 'package:salepilot_desktop/data/models/product.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';
import 'package:salepilot_desktop/features/pos/cart_controller.dart';

/// What the till quotes the customer, and how it names the tax on the paper.
///
/// Until this suite existed the desktop till applied one flat rate to the whole
/// basket and added it on top of the price. Two stores were charged wrongly by
/// that: one selling a mix of zero-rated staples and standard-rated goods (the
/// staples were taxed), and one quoting tax-inclusive shelf prices (the tax was
/// charged twice). Both are pinned below, because the server recomputes the tax
/// when the sale lands — so a till that gets this wrong quotes one figure and
/// banks another, with nothing on screen to say so.

Product product({
  String id = 'p1',
  double price = 100,
  double stock = 99,
  String taxClass = 'standard',
}) => Product(
  id: id,
  name: 'Item $id',
  sku: id.toUpperCase(),
  price: price,
  stock: stock,
  status: 'active',
  taxClass: taxClass,
);

StoreSettings settings({double rate = 16, bool inclusive = false}) =>
    StoreSettings(taxRate: rate, pricesIncludeTax: inclusive);

CartController till({double rate = 16, bool inclusive = false}) {
  final c = CartController();
  c.setTaxConfig(ratePct: rate, pricesIncludeTax: inclusive);
  return c;
}

void main() {
  group('the till quotes what the server will charge', () {
    test('a single-rate basket is unchanged by the new engine', () {
      final c = till();
      c.addProduct(product(price: 100));
      final t = c.state.totals();
      expect(t.subtotal, 100);
      expect(t.tax, 16);
      expect(t.total, 116);
    });

    test('zero-rated goods in a mixed basket are not taxed', () {
      final c = till();
      c.addProduct(product(id: 'meal', price: 200, taxClass: 'zero'));
      c.addProduct(product(id: 'soap', price: 100));
      final t = c.state.totals();
      // Only the soap carries tax. The old flat rate charged 48 here.
      expect(t.subtotal, 300);
      expect(t.tax, 16);
      expect(t.total, 316);
    });

    test('exempt goods are not taxed either, and are reported apart', () {
      final c = till();
      c.addProduct(product(id: 'rent', price: 500, taxClass: 'exempt'));
      final t = c.state.totals();
      expect(t.tax, 0);
      expect(t.total, 500);
      expect(t.byClass.single.taxClass.wireValue, 'exempt');
    });

    test('a tax-inclusive price is not taxed twice', () {
      final c = till(inclusive: true);
      c.addProduct(product(price: 116));
      final t = c.state.totals();
      // The customer pays the marked price; the tax is extracted from it.
      expect(t.total, 116);
      expect(t.subtotal, 100);
      expect(t.tax, 16);
    });

    test('a discount is spread across a mixed basket in proportion', () {
      final c = till();
      c.addProduct(product(id: 'meal', price: 200, taxClass: 'zero'));
      c.addProduct(product(id: 'soap', price: 100));
      c.setDiscount(30, DiscountType.amount);
      final t = c.state.totals();
      expect(t.subtotal, 300);
      expect(t.discountAmount, 30);
      expect(t.tax, closeTo(14.4, 1e-9));
      expect(t.total, closeTo(284.4, 1e-9));
    });

    test('total is always subtotal − discount + tax, before settlement', () {
      final c = till(inclusive: true);
      c.addProduct(product(id: 'a', price: 19.99, taxClass: 'zero'));
      c.addProduct(product(id: 'b', price: 3.33));
      c.setDiscount(10, DiscountType.percentage);
      final t = c.state.totals();
      expect(
        t.totalBeforeCredit,
        closeTo(t.subtotal - t.discountAmount + t.tax, 0.005),
      );
    });

    test('the per-class breakdown adds up to the tax charged', () {
      final c = till();
      c.addProduct(product(id: 'a', price: 12.5, taxClass: 'zero'));
      c.addProduct(product(id: 'b', price: 12.5));
      c.addProduct(product(id: 'c', price: 12.5, taxClass: 'exempt'));
      c.setDiscount(7.77, DiscountType.amount);
      final t = c.state.totals();
      final summed = t.byClass.fold<double>(0, (a, cls) => a + cls.tax);
      expect(double.parse(summed.toStringAsFixed(2)), t.tax);
    });
  });

  group('the class travels with the line, not the catalog', () {
    test('a line added from a product keeps its class', () {
      final c = till();
      c.addProduct(product(taxClass: 'zero'));
      expect(c.state.items.single.taxClass, 'zero');
    });

    test('a held sale restored from JSON keeps its class', () {
      // A held order is rebuilt from JSON with no catalog beside it. A line
      // that lost its class would be re-taxed as standard, quietly changing a
      // total the customer was already quoted.
      final original = CartItem(
        productId: 'p1',
        name: 'Mealie meal',
        sku: 'P1',
        price: 200,
        quantity: 1,
        stock: 5,
        taxClass: 'zero',
      );
      final restored = CartItem.fromJson(original.toJson());
      expect(restored.taxClass, 'zero');
    });

    test('a line from a server that predates the field is standard-rated', () {
      final restored = CartItem.fromJson({
        'productId': 'p1',
        'name': 'Soap',
        'sku': 'P1',
        'price': 100,
        'quantity': 1,
        'stock': 5,
      });
      expect(restored.taxClass, 'standard');
    });

    test('an unrecognised class is read as standard, not as untaxed', () {
      expect(product(taxClass: 'nonsense').taxClass, 'standard');
      expect(
        Product.fromJson({
          'id': 'p1',
          'name': 'X',
          'sku': 'X',
          'price': 1,
          'stock': 1,
          'taxClass': 'VAT-ish',
        }).taxClass,
        'standard',
      );
    });

    test('the snake_case key the server uses is read too', () {
      expect(
        Product.fromJson({
          'id': 'p1',
          'name': 'X',
          'sku': 'X',
          'price': 1,
          'stock': 1,
          'tax_class': 'exempt',
        }).taxClass,
        'exempt',
      );
    });
  });

  group('how the tax line is named', () {
    test('states the rate when the whole basket carried it', () {
      expect(
        taxLineLabel(netOfGoods: 100, tax: 16, settings: settings()),
        'Tax (16%)',
      );
    });

    test('omits the rate on a mixed basket', () {
      // "Tax (16%)" beside K16 on K300 of goods is a false statement on a
      // document a customer may hand to their own accountant.
      expect(
        taxLineLabel(netOfGoods: 300, tax: 16, settings: settings()),
        'Tax',
      );
    });

    test('says what an inclusive price already contained', () {
      expect(
        taxLineLabel(
          netOfGoods: 100,
          tax: 16,
          settings: settings(inclusive: true),
        ),
        'Includes tax (16%)',
      );
    });

    test('trims a fractional rate the way a shopkeeper writes it', () {
      expect(
        taxLineLabel(netOfGoods: 100, tax: 7.5, settings: settings(rate: 7.5)),
        'Tax (7.5%)',
      );
    });

    test('names the tax without a rate when the store charges none', () {
      expect(
        taxLineLabel(netOfGoods: 100, tax: 0, settings: settings(rate: 0)),
        'Tax',
      );
    });
  });
}
