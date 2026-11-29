import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/features/sales/sale_summary.dart';

/// A sales list is only scannable if the row says what was bought. These pin
/// down the summary a cashier reads when the customer has lost their receipt.
void main() {
  CartItem item(String name, {double price = 10, double quantity = 1}) => CartItem(
        productId: name,
        name: name,
        sku: name,
        price: price,
        quantity: quantity,
        stock: 100,
      );

  Sale saleOf(List<CartItem> cart) => Sale(
        transactionId: 't1',
        timestamp: '2026-08-01T10:00:00Z',
        cart: cart,
        subtotal: 0,
        tax: 0,
        discount: 0,
        total: 0,
        amountPaid: 0,
        paymentStatus: 'paid',
      );

  group('saleItemsSummary', () {
    test('names the item on a single-item sale', () {
      expect(saleItemsSummary(saleOf([item('Bread')])), 'Bread');
    });

    test('leads with the biggest line, which is what a customer names', () {
      final summary = saleItemsSummary(saleOf([
        item('Chewing gum', price: 2),
        item('Cooking Oil 2L', price: 89.90),
      ]));
      // Not cart order: the server aggregates carts with json_agg(DISTINCT …)
      // so cart order is not even stable between two copies of one sale.
      expect(summary, 'Cooking Oil 2L, Chewing gum');
    });

    test('is stable regardless of the order the cart arrived in', () {
      final a = saleItemsSummary(saleOf([item('A', price: 5), item('B', price: 50)]));
      final b = saleItemsSummary(saleOf([item('B', price: 50), item('A', price: 5)]));
      expect(a, b);
    });

    test('counts the quantity when there is more than one', () {
      expect(saleItemsSummary(saleOf([item('Sugar 1kg', quantity: 2)])), '2x Sugar 1kg');
    });

    test('leaves a single unit uncounted, which would only add noise', () {
      expect(saleItemsSummary(saleOf([item('Sugar 1kg')])), isNot(contains('1x')));
    });

    test('weighs goods without printing a bare decimal point', () {
      expect(saleItemsSummary(saleOf([item('Tomatoes', quantity: 1.5)])), '1.5x Tomatoes');
      expect(saleItemsSummary(saleOf([item('Beef', quantity: 2.0)])), '2x Beef');
    });

    test('says how many more rather than running off the row', () {
      final summary = saleItemsSummary(saleOf([
        item('A', price: 100),
        item('B', price: 90),
        item('C', price: 80),
        item('D', price: 70),
      ]));
      expect(summary, 'A, B  +2 more');
    });

    test('gives nothing for a sale with no cart, so the caller can fall back', () {
      // A freeform Hustle-mode amount, or a sale fetched without its items.
      expect(saleItemsSummary(saleOf(const [])), '');
      expect(saleItemsSummary(saleOf([item('   ')])), '');
    });
  });

  group('formatQuantity', () {
    test('drops the decimal on whole numbers', () {
      expect(formatQuantity(3), '3');
      expect(formatQuantity(3.0), '3');
    });

    test('keeps a real fraction, for goods sold by weight', () {
      expect(formatQuantity(0.5), '0.5');
      expect(formatQuantity(1.25), '1.25');
    });
  });

  group('saleItemCount', () {
    test('adds up what is in the bag, weights included', () {
      expect(saleItemCount(saleOf([item('A', quantity: 2), item('B', quantity: 1.5)])), 3.5);
    });
  });
}
