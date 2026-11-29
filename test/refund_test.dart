import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/core/tax/refund.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';
import 'package:salepilot_desktop/features/pos/refund_quote.dart';

/// The refund rule, pinned to the SERVER's own numbers.
///
/// Every case below is lifted from `s-back/tests/refund.test.mjs`, including
/// the figures that suite records for the old flat-rate till — because the
/// server decides the refund and ignores what the till sends, so a till that
/// computes it differently simply lies to the cashier about what is about to
/// be paid out.
///
/// The desktop till had its own variant of the bug: tax refunded in proportion
/// to the sale's stored subtotal. That over-refunded zero-rated and exempt
/// goods, and got worse once the till began storing an ex-tax subtotal, since
/// the ratio then had a smaller denominator than the shelf value it was
/// dividing.
SoldLine line(
  String productId,
  double price,
  double quantity, [
  String taxClass = 'standard',
  double returned = 0,
]) => SoldLine(
  productId: productId,
  price: price,
  quantity: quantity,
  returned: returned,
  taxClass: taxClass,
);

const std16 = [SaleTaxRow(taxClass: 'standard', ratePct: 16)];

({String productId, double quantity}) back(String productId, double quantity) =>
    (productId: productId, quantity: quantity);

void main() {
  group('mixed tax classes (prices exclusive, 16%)', () {
    // Bread 100 standard (+16), Maize meal 50 zero-rated: charged 166.
    final mixed = [line('bread', 100, 1), line('maize', 50, 1, 'zero')];
    const mixedSale = SaleFigures(
      subtotal: 150,
      total: 166,
      taxBreakdown: std16,
    );

    test('a zero-rated item refunds its price, no tax (old till: 58.00)', () {
      expect(computeRefund(mixed, [back('maize', 1)], mixedSale, 16).amount, 50);
    });

    test('a standard item refunds price + 16%', () {
      expect(
        computeRefund(mixed, [back('bread', 1)], mixedSale, 16).amount,
        116,
      );
    });

    test("the tax part is only the standard item's", () {
      expect(computeRefund(mixed, [back('bread', 1)], mixedSale, 16).tax, 16);
    });
  });

  group('tax-inclusive prices', () {
    // Two items at 116 incl. 16% tax: subtotal stored 200, total 232.
    final incl = [line('soap', 116, 2)];
    const inclSale = SaleFigures(
      subtotal: 200,
      total: 232,
      taxBreakdown: std16,
    );

    test('inclusive prices are detected from the sale', () {
      expect(pricesIncludedTax(incl, inclSale, 16), isTrue);
    });

    test('returning one refunds the shelf price 116 (old till: 134.56)', () {
      expect(computeRefund(incl, [back('soap', 1)], inclSale, 16).amount, 116);
    });
  });

  group('discounts', () {
    // Two at 100, 20 off (ex-tax), 16%: net 180, tax 28.80, total 208.80.
    final disc = [line('a', 100, 1), line('b', 100, 1)];
    const discSale = SaleFigures(
      subtotal: 200,
      total: 208.8,
      taxBreakdown: std16,
    );

    test('one of two refunds its share of the discounted total', () {
      expect(computeRefund(disc, [back('a', 1)], discSale, 16).amount, 104.4);
    });

    test('the last return takes exactly what is left', () {
      final after = [line('a', 100, 1, 'standard', 1), line('b', 100, 1)];
      final r = computeRefund(
        after,
        [back('b', 1)],
        const SaleFigures(
          subtotal: 200,
          total: 208.8,
          taxBreakdown: std16,
          alreadyRefunded: 104.4,
        ),
        16,
      );
      expect(r.amount, 104.4);
    });

    test('rounding never strands a cent: 3 x 33.33 total 100 in full', () {
      final three = [line('x', 33.33, 3, 'zero')];
      const s = SaleFigures(subtotal: 99.99, total: 100, taxBreakdown: std16);
      expect(computeRefund(three, [back('x', 3)], s, 16).amount, 100);
    });
  });

  group('history and extras', () {
    final mixed = [line('bread', 100, 1), line('maize', 50, 1, 'zero')];
    const mixedSale = SaleFigures(
      subtotal: 150,
      total: 166,
      taxBreakdown: std16,
    );

    test("the rate on the receipt wins over today's setting", () {
      // A sale from before a rate change is refunded at what the customer
      // actually paid.
      expect(computeRefund(mixed, [back('bread', 1)], mixedSale, 0).amount, 116);
    });

    test('a delivery fee is not refunded with the goods', () {
      const s = SaleFigures(
        subtotal: 150,
        total: 191,
        deliveryFee: 25,
        taxBreakdown: std16,
      );
      expect(
        computeRefund(mixed, [back('bread', 1), back('maize', 1)], s, 16).amount,
        166,
      );
    });

    test('never more than is left on the sale', () {
      expect(
        computeRefund(
          mixed,
          [back('bread', 1)],
          const SaleFigures(
            subtotal: 150,
            total: 166,
            taxBreakdown: std16,
            alreadyRefunded: 100,
          ),
          16,
        ).amount,
        66,
      );
    });

    test('net + tax always equals the refund', () {
      final disc = [line('a', 100, 1), line('b', 100, 1)];
      const discSale = SaleFigures(
        subtotal: 200,
        total: 208.8,
        taxBreakdown: std16,
      );
      final r = computeRefund(disc, [back('a', 1)], discSale, 16);
      expect(((r.net + r.tax) * 100).round() / 100, r.amount);
    });

    test('no rate on the sale falls back to the store\'s', () {
      const noBreakdown = SaleFigures(subtotal: 100, total: 116);
      expect(rateOfSale(noBreakdown, 16), 16);
      expect(rateOfSale(mixedSale, 16), 16);
    });
  });

  group('edges a till actually hits', () {
    test('selecting nothing refunds nothing', () {
      expect(
        refundForSale(
          soldLines: [line('a', 100, 1)],
          returnedQuantities: const {'a': 0},
          saleSubtotal: 100,
          saleTotal: 116,
          deliveryFee: 0,
          alreadyRefunded: 0,
          taxBreakdown: std16,
          storeRatePct: 16,
        ).amount,
        0,
      );
    });

    test('a fully refunded sale gives back nothing more', () {
      expect(
        computeRefund(
          [line('a', 100, 1)],
          [back('a', 1)],
          const SaleFigures(
            subtotal: 100,
            total: 116,
            taxBreakdown: std16,
            alreadyRefunded: 116,
          ),
          16,
        ).amount,
        0,
      );
    });

    test('an empty sale cannot divide by zero', () {
      expect(
        computeRefund(
          const [],
          [back('ghost', 1)],
          const SaleFigures(subtotal: 0, total: 0),
          16,
        ).amount,
        0,
      );
    });

    test('a line not on the sale is ignored, not guessed at', () {
      expect(
        computeRefund(
          [line('a', 100, 1)],
          [back('not-on-this-sale', 1)],
          const SaleFigures(subtotal: 100, total: 116, taxBreakdown: std16),
          16,
        ).amount,
        0,
      );
    });
  });

  group('reading the figures off a real sale', () {
    // The mapping is what the two dialogs share, and where a wrong argument —
    // the sale's total where its subtotal was meant — would be invisible on
    // screen. These pin it to the sale rather than to hand-built figures.
    Sale soldMixed({
      double totalRefunded = 0,
      double deliveryFee = 0,
      List<SaleTaxRow>? breakdown = std16,
    }) => Sale(
      transactionId: 'SALE-1',
      timestamp: '2026-11-26T10:00:00.000Z',
      cart: [
        CartItem(
          productId: 'bread',
          name: 'Bread',
          sku: 'BRD',
          price: 100,
          quantity: 1,
          stock: 5,
        ),
        CartItem(
          productId: 'maize',
          name: 'Mealie meal',
          sku: 'MZE',
          price: 50,
          quantity: 1,
          stock: 5,
          taxClass: 'zero',
        ),
      ],
      subtotal: 150,
      tax: 16,
      discount: 0,
      total: 166 + deliveryFee,
      amountPaid: 166 + deliveryFee,
      paymentStatus: 'paid',
      deliveryFee: deliveryFee,
      totalRefunded: totalRefunded,
      taxBreakdown: breakdown,
    );

    final settings = StoreSettings(taxRate: 16);

    test('a zero-rated line off a mixed sale refunds its price only', () {
      final r = refundQuoteFor(soldMixed(), {'maize': 1}, settings);
      expect(r.amount, 50);
      expect(r.tax, 0);
    });

    test('a standard line off the same sale refunds price plus tax', () {
      final r = refundQuoteFor(soldMixed(), {'bread': 1}, settings);
      expect(r.amount, 116);
      expect(r.tax, 16);
    });

    test("honours what the sale has already given back", () {
      final r = refundQuoteFor(
        soldMixed(totalRefunded: 100),
        {'bread': 1},
        settings,
      );
      expect(r.amount, 66);
    });

    test('prices a SECOND return off the charged total, not the netted one', () {
      // The shape the sales endpoint actually sends once a sale has had goods
      // back: `total` is `(s.total - total_refunded)`, and the charged figure
      // comes separately as `originalTotal`. The server prices a return off
      // `sales.total` — the charged one — so the till must too.
      //
      // Reading `total` as the charged total took the prior refund off twice:
      // once inside the total and again as alreadyRefunded. Here that made the
      // refundable ceiling 66 - 100 = -34, floored to 0, and the customer was
      // told the bread they were handing back was worth nothing.
      final afterFirstReturn = Sale(
        transactionId: 'SALE-1',
        timestamp: '2026-11-26T10:00:00.000Z',
        cart: [
          CartItem(
            productId: 'bread',
            name: 'Bread',
            sku: 'BRD',
            price: 100,
            quantity: 1,
            stock: 5,
          ),
          CartItem(
            productId: 'maize',
            name: 'Mealie meal',
            sku: 'MZE',
            price: 50,
            quantity: 1,
            stock: 5,
            taxClass: 'zero',
            returnedQuantity: 1,
          ),
        ],
        subtotal: 150,
        tax: 16,
        discount: 0,
        // As the wire sends it: 166 charged, 50 given back for the maize.
        total: 116,
        originalTotal: 166,
        totalRefunded: 50,
        amountPaid: 116,
        paymentStatus: 'paid',
        taxBreakdown: std16,
      );

      final r = refundQuoteFor(afterFirstReturn, {'bread': 1}, settings);
      expect(r.amount, 116);
      expect(r.tax, 16);
    });

    test('a sale never returned against reads its charged total off total', () {
      // No originalTotal on the wire until a refund exists, so the fallback
      // has to be `total` — and it has to stay right.
      expect(soldMixed().chargedTotal, 166);
      expect(soldMixed(totalRefunded: 100).chargedTotal, 166);
    });

    test('does not refund a delivery fee with the goods', () {
      final r = refundQuoteFor(
        soldMixed(deliveryFee: 25),
        {'bread': 1, 'maize': 1},
        settings,
      );
      expect(r.amount, 166);
    });

    test("refunds at the rate the sale was charged, not today's", () {
      // The store has since dropped its rate to zero; the customer still gets
      // back the tax they actually paid.
      final r = refundQuoteFor(
        soldMixed(),
        {'bread': 1},
        StoreSettings(taxRate: 0),
      );
      expect(r.amount, 116);
    });

    test('falls back to the store rate when the sale carries no breakdown', () {
      final r = refundQuoteFor(
        soldMixed(breakdown: null),
        {'bread': 1},
        settings,
      );
      expect(r.amount, 116);
    });

    test('a line already fully returned is worth nothing more', () {
      final sale = Sale(
        transactionId: 'SALE-2',
        timestamp: '2026-11-26T10:00:00.000Z',
        cart: [
          CartItem(
            productId: 'bread',
            name: 'Bread',
            sku: 'BRD',
            price: 100,
            quantity: 2,
            stock: 5,
            returnedQuantity: 2,
          ),
        ],
        subtotal: 200,
        tax: 32,
        discount: 0,
        total: 232,
        amountPaid: 232,
        paymentStatus: 'paid',
        totalRefunded: 232,
        taxBreakdown: std16,
      );
      expect(sale.cart.single.returnableQuantity, 0);
      expect(refundQuoteFor(sale, {'bread': 1}, settings).amount, 0);
    });
  });
}
