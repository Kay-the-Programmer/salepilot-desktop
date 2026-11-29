import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/models/customer.dart';
import 'package:salepilot_desktop/data/models/product.dart';
import 'package:salepilot_desktop/features/pos/cart_controller.dart';

/// Exchanges at the counter: goods come back, replacements go out, and only the
/// difference changes hands. The arithmetic below is what the cashier is told
/// to collect (or hand back), so it is worth pinning down.
void main() {
  Product p({String id = 'p1', double price = 30}) => Product(
        id: id, name: 'Lager 375ml', sku: id, price: price, stock: 100,
        status: 'active', unitOfMeasure: 'unit',
      );

  test('credit pays for the replacement, only the difference is collected', () {
    final c = CartController();
    c.addProduct(p(price: 30));   // replacement worth 30
    c.addProduct(p(id: 'p2', price: 25));

    c.applyExchangeCredit(40, fromSaleId: 'SALE-1');
    final t = c.state.totals();

    expect(t.subtotal, 55);
    expect(t.exchangeCredit, 40);
    expect(t.total, 15, reason: 'customer tops up the 15 difference');
    expect(t.refundDue, 0);
  });

  test('when the returned goods are worth more, the shop hands the rest back', () {
    final c = CartController();
    c.addProduct(p(price: 30)); // replacement cheaper than what came back

    c.applyExchangeCredit(50);
    final t = c.state.totals();

    expect(t.exchangeCredit, 30, reason: 'only 30 of the credit is spent');
    expect(t.total, 0, reason: 'nothing left to collect');
    expect(t.refundDue, 20, reason: 'the balance goes back to the customer');
  });

  test('an even swap collects nothing and refunds nothing', () {
    final c = CartController();
    c.addProduct(p(price: 30));
    c.applyExchangeCredit(30);

    final t = c.state.totals();
    expect(t.total, 0);
    expect(t.refundDue, 0);
    expect(t.exchangeCredit, 30);
  });

  test('the credit is spent after any store credit, never twice', () {
    final c = CartController();
    c.addProduct(p(price: 100));
    c.setCustomer(Customer(id: 'c1', name: 'Regular', storeCredit: 20));
    c.applyStoreCredit();
    c.applyExchangeCredit(50);

    final t = c.state.totals();
    expect(t.appliedStoreCredit, 20);
    expect(t.exchangeCredit, 50);
    expect(t.total, 30, reason: '100 - 20 store credit - 50 exchange');
  });

  test('the credit does not survive into the next customer\'s sale', () {
    final c = CartController();
    c.addProduct(p(price: 30));
    c.applyExchangeCredit(40, fromSaleId: 'SALE-1');
    expect(c.state.exchangeCredit, 40);

    c.clear();

    expect(c.state.exchangeCredit, 0, reason: 'a fresh sale starts with no credit');
    expect(c.state.exchangeSaleId, isNull);
    expect(c.state.totals().total, 0);
  });

  test('two returns in one exchange add up', () {
    final c = CartController();
    c.addProduct(p(price: 100));
    c.applyExchangeCredit(30);
    c.applyExchangeCredit(20);

    expect(c.state.exchangeCredit, 50);
    expect(c.state.totals().total, 50);
  });
}
