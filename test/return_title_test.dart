import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/features/pos/widgets/return_dialogs.dart';

/// A cashier processing a return is looking at the goods on the counter, not a
/// receipt number. Both return steps are titled by what was sold.
void main() {
  Sale saleWith(List<CartItem> cart, {String id = 'SALE-1783245599252-crkrrwb'}) => Sale(
        transactionId: id,
        timestamp: '2026-03-01T10:00:00Z',
        cart: cart,
        subtotal: 100,
        tax: 0,
        discount: 0,
        total: 100,
        amountPaid: 100,
        paymentStatus: 'paid',
      );

  CartItem item(String name, double qty) =>
      CartItem(productId: name, name: name, sku: name, price: 10, quantity: qty, stock: 5);

  test('a single line reads as the product', () {
    expect(saleGoodsTitle(saleWith([item('Sourdough', 1)])), 'Sourdough');
  });

  test('a quantity above one is shown', () {
    expect(saleGoodsTitle(saleWith([item('Sourdough', 2)])), '2× Sourdough');
  });

  test('weighed goods do not render as "2.0x"', () {
    expect(saleGoodsTitle(saleWith([item('Tomatoes', 1.5)])), '1.5× Tomatoes');
  });

  test('a basket names the first line and counts the rest', () {
    final title = saleGoodsTitle(saleWith([item('Sourdough', 1), item('Cola', 1), item('Milk', 1)]));
    expect(title, 'Sourdough +2 more');
  });

  test('a search term promotes the MATCHING line so every hit shows why', () {
    final sale = saleWith([item('Sourdough', 1), item('Cola', 1), item('Milk', 1)]);
    expect(saleGoodsTitle(sale, 'cola'), 'Cola +2 more');
  });

  test('falls back to the receipt number only when the cart is unknown', () {
    // Never the raw transaction id: it is shortened the way a printed receipt
    // shows it.
    expect(saleGoodsTitle(saleWith(const [])), 'Receipt 52-CRKRRWB');
  });
}
