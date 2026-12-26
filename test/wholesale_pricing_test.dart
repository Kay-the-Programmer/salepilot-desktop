import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/core/pricing/wholesale_pricing.dart';
import 'package:salepilot_desktop/data/models/product.dart';
import 'package:salepilot_desktop/features/pos/price_cart.dart';
import 'package:salepilot_desktop/data/models/customer.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/features/pos/cart_controller.dart';

/// Number for number with salepilot/utils/wholesalePricing.test.ts and
/// s-back/tests/wholesale-rules.test.mjs. The same file runs on the phone.
void main() {
  // K20 on the shelf, K18 wholesale, K17.50 from 12, a carton of 24 at K400.
  const tiers = [
    {'minQty': 12, 'price': 17.5},
  ];
  const packs = [
    {'name': 'Carton', 'units': 24, 'price': 400, 'barcode': 'CTN1'},
  ];
  LinePrice at(double qty, bool buyer, {Object? w = 18, Object? t = tiers, Object? p = packs}) =>
      priceLine(20, wholesalePrice: w, priceTiers: t, sellPacks: p, quantity: qty, wholesaleCustomer: buyer);

  test('shelf price, or the wholesale price to a wholesale buyer', () {
    final a = at(5, false);
    expect([a.unitPrice, a.total, a.soldAs, a.reason], [20, 100, null, null]);
    final b = at(5, true);
    expect([b.unitPrice, b.total, b.soldAs, b.reason], [18, 90, null, 'wholesale']);
  });

  test('a quantity break opens from its exact quantity', () {
    expect(at(11, false).unitPrice, 20);
    final r = at(12, false);
    expect([r.unitPrice, r.total, r.reason], [17.5, 210, 'break']);
  });

  test('three cartons and five loose', () {
    final r = at(77, true);
    expect(r.total, 1287.5);
    expect(r.soldAs, '3 × Carton (24) + 5');
    expect((r.unitPrice * 77 * 100).round() / 100, 1287.5);
  });

  test('never dearer than the shelf price', () {
    final r = at(10, true, w: 25, t: const [
      {'minQty': 2, 'price': 22},
    ], p: const [
      {'name': 'Carton', 'units': 10, 'price': 250},
    ]);
    expect([r.unitPrice, r.total, r.soldAs, r.reason], [20, 200, null, null]);
  });

  test('half-filled rows are dropped', () {
    final t = cleanTiers([
      {'minQty': 12, 'price': ''},
      {'minQty': '48', 'price': '16.2'},
    ]);
    expect(t.map((x) => [x.minQty, x.price]), [
      [48, 16.2],
    ]);
    expect(cleanPacks([
      {'units': 1, 'price': 5},
      null,
    ]), isEmpty);
  });

  group('priceCart', () {
    final soap = Product(
      id: 'a',
      name: 'Soap',
      sku: '',
      price: 20,
      costPrice: 10,
      stock: 100,
      status: 'active',
      wholesalePrice: 18,
      priceTiers: tiers,
      sellPacks: packs,
    );
    final products = {'a': soap};
    CartItem line({double qty = 24, double? list = 20, double price = 20}) => CartItem(
          productId: 'a',
          name: 'Soap',
          sku: '',
          price: price,
          listPrice: list,
          quantity: qty,
          stock: 100,
        );

    test('follows the customer and the quantity', () {
      final l = priceCart([line()], products, enabled: true, buyer: false).single;
      expect(l.price * l.quantity, closeTo(400, 0.01));
      expect(l.soldAs, '1 × Carton (24)');
      expect(priceCart([line(qty: 5)], products, enabled: true, buyer: true).single.price, 18);
    });

    test('back to the shelf price when the reason goes', () {
      final priced = priceCart([line()], products, enabled: true, buyer: true);
      final fewer = priceCart([priced.single.copyWith(quantity: 2)], products, enabled: true, buyer: false).single;
      expect([fewer.price, fewer.soldAs, fewer.priceReason], [20, null, null]);
      expect(priceCart(priced, products, enabled: false, buyer: true).single.price, 20);
    });

    test('a retail shop, and a price agreed on a bill, are left alone', () {
      final cart = [line(), line(list: null, price: 9)];
      expect(identical(priceCart(cart, products, enabled: false, buyer: false), cart), isTrue);
      expect(priceCart(cart, products, enabled: true, buyer: true)[1].price, 9);
    });

    test('a pack is found by its barcode', () {
      expect(packForCode([soap], ' ctn1 ')?.pack.units, 24);
      expect(packForCode([soap], 'nope'), isNull);
    });

    test('the till cart follows the customer and a scanned carton', () {
      final cart = CartController()..setWholesale(enabled: true, products: [soap]);
      cart.addProduct(soap, units: 24);
      expect(cart.state.items.single.soldAs, '1 × Carton (24)');
      expect(cart.state.items.single.lineTotal, closeTo(400, 0.01));
      cart.setQuantity('a', 5);
      expect(cart.state.items.single.price, 20);
      cart.setCustomer(Customer(id: 'w', name: 'Trader', isWholesale: true));
      expect(cart.state.items.single.price, 18);
      cart.setCustomer(null);
      expect(cart.state.items.single.price, 20);
      expect(cart.state.items.single.toJson()['soldAs'], isNull);
    });
  });
}
