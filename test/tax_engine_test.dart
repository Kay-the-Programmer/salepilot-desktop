import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/core/tax/tax_engine.dart';

/// This engine is a port of `src/services/tax.ts` in s-back, which the web till
/// mirrors in `utils/tax.ts` and the Android app in its own `tax_engine.dart`.
/// The numbers below are the ones all of those suites pin — that is the point
/// of the file: the till quotes a customer a total before the server has seen
/// the sale, and the server then recomputes it as the authority. If the four
/// drift apart a shopper is quoted one figure and charged another, which is not
/// an error any one of them can detect alone.
///
/// Kept deliberately identical to `tax_engine_test.dart` in the Android repo so
/// the two can be diffed.
const exclusive = TaxConfig(standardRatePct: 16, pricesIncludeTax: false);
const inclusive = TaxConfig(standardRatePct: 16, pricesIncludeTax: true);

TaxLine line(
  double price,
  double quantity, [
  TaxClass taxClass = TaxClass.standard,
]) => TaxLine(price: price, quantity: quantity, taxClass: taxClass);

void main() {
  group('tax classes', () {
    test('charges the store rate on standard goods and nothing else', () {
      expect(rateFor(TaxClass.standard, 16), 0.16);
      expect(rateFor(TaxClass.zero, 16), 0);
      expect(rateFor(TaxClass.exempt, 16), 0);
    });

    test('treats an unknown class as taxable rather than exempt', () {
      // Over-collecting is a complaint at the counter the same day;
      // under-collecting is a debt discovered at audit.
      expect(toTaxClass(null), TaxClass.standard);
      expect(toTaxClass('nonsense'), TaxClass.standard);
      expect(toTaxClass('zero'), TaxClass.zero);
      expect(toTaxClass('exempt'), TaxClass.exempt);
    });
  });

  group('prices excluding tax', () {
    test('reproduces flat-rate maths for a single-rate store', () {
      final r = computeTax([line(100, 2), line(50, 1)], 0, exclusive);
      expect([r.subtotal, r.tax, r.total], [250, 40, 290]);
    });

    test('taxes only the taxable half of a mixed basket', () {
      // The bug this replaces: one rate on the subtotal charged tax on the
      // zero-rated mealie meal as well as the soap.
      final r = computeTax(
        [line(200, 1, TaxClass.zero), line(100, 1)],
        0,
        exclusive,
      );
      expect([r.subtotal, r.tax, r.total], [300, 16, 316]);
    });

    test('spreads a discount across the basket in proportion', () {
      final r = computeTax(
        [line(200, 1, TaxClass.zero), line(100, 1)],
        30,
        exclusive,
      );
      expect([r.subtotal, r.discount, r.tax, r.total], [300, 30, 14.4, 284.4]);
    });
  });

  group('prices including tax', () {
    test('extracts the tax instead of adding it, so the price stands', () {
      final r = computeTax([line(116, 1)], 0, inclusive);
      expect([r.subtotal, r.tax, r.total], [100, 16, 116]);
    });

    test('leaves a zero-rated inclusive price whole', () {
      final r = computeTax([line(116, 1, TaxClass.zero)], 0, inclusive);
      expect([r.subtotal, r.tax, r.total], [116, 0, 116]);
    });

    test('takes a discount off what the customer sees', () {
      final r = computeTax([line(116, 1)], 16, inclusive);
      expect(r.total, 100);
      expect(r.tax, lessThan(16));
    });
  });

  group('invariants every sale depends on', () {
    final baskets = <({List<TaxLine> lines, double discount})>[
      (lines: [line(100, 3), line(45.5, 2, TaxClass.zero)], discount: 0),
      (lines: [line(19.99, 7), line(3.33, 11, TaxClass.exempt)], discount: 25),
      (lines: [line(0.05, 3), line(1234.56, 1)], discount: 1000),
      (
        lines: [
          line(12.5, 2, TaxClass.zero),
          line(12.5, 2),
          line(12.5, 2, TaxClass.exempt),
        ],
        discount: 7.77,
      ),
    ];

    double round2(double v) => double.parse(v.toStringAsFixed(2));

    for (final config in [exclusive, inclusive]) {
      final mode = config.pricesIncludeTax ? 'inclusive' : 'exclusive';
      for (var i = 0; i < baskets.length; i++) {
        final basket = baskets[i];

        test(
          '$mode basket ${i + 1} holds total = subtotal − discount + tax',
          () {
            // The sales row, the ledger and the dashboard all assume this. A
            // cent of drift unbalances the journal entry and the sale is
            // rejected outright.
            final r = computeTax(basket.lines, basket.discount, config);
            expect(r.total, round2(r.subtotal - r.discount + r.tax));
          },
        );

        test('$mode basket ${i + 1} breakdown sums to the tax charged', () {
          final r = computeTax(basket.lines, basket.discount, config);
          expect(round2(r.byClass.fold<double>(0, (a, c) => a + c.tax)), r.tax);
          expect(
            round2(r.byClass.fold<double>(0, (a, c) => a + c.net)),
            round2(r.subtotal - r.discount),
          );
        });
      }
    }
  });

  group('edges', () {
    test('returns zeros for an empty basket rather than NaN', () {
      final r = computeTax([], 0, exclusive);
      expect([r.subtotal, r.discount, r.tax, r.total], [0, 0, 0, 0]);
    });

    test('cannot be discounted below nothing', () {
      expect(computeTax([line(50, 1)], 9999, exclusive).total, 0);
    });

    test('ignores a line whose price is not a number', () {
      final r = computeTax([line(double.nan, 2), line(100, 1)], 0, exclusive);
      expect([r.subtotal, r.tax], [100, 16]);
    });

    test('a store with no tax rate charges none', () {
      final r = computeTax(
        [line(100, 1)],
        0,
        const TaxConfig(standardRatePct: 0, pricesIncludeTax: false),
      );
      expect([r.subtotal, r.tax, r.total], [100, 0, 100]);
    });
  });
}
