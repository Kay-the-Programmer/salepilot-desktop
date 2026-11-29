/// What tax is due on a sale, line by line.
///
/// A straight port of the server's `s-back/src/services/tax.ts`, which the web
/// till mirrors in `salepilot/utils/tax.ts` and the Android app in
/// `salepilot_mobile_v2/lib/core/tax/tax_engine.dart`. All four must agree: the
/// till shows the customer a total before the server has seen the sale, and the
/// server recomputes the tax when it arrives — if they disagree the shopper is
/// quoted one figure and charged another. (That is exactly what happened while
/// this till applied one flat rate to the whole basket: a mixed basket was
/// over-taxed, and tax-inclusive prices were taxed twice.)
///
/// Two things vary and both live here:
///  * **Tax class per product** — standard, zero-rated or exempt. Zero and
///    exempt both attract no tax, but a VAT return reports them differently:
///    zero-rated supplies are taxable at 0%, exempt ones are outside the tax.
///  * **Whether prices already include tax.** Shelf prices here are usually
///    quoted tax-inclusive, in which case tax is extracted, not added.
library;

enum TaxClass { standard, zero, exempt }

/// In the order a VAT return reads them — the breakdown keeps this order.
const taxClasses = <TaxClass>[
  TaxClass.standard,
  TaxClass.zero,
  TaxClass.exempt,
];

extension TaxClassWire on TaxClass {
  String get wireValue => switch (this) {
    TaxClass.standard => 'standard',
    TaxClass.zero => 'zero',
    TaxClass.exempt => 'exempt',
  };
}

/// Anything unrecognised is treated as standard-rated — the safe default is to
/// charge tax and be corrected, not to under-collect silently.
TaxClass toTaxClass(Object? value) => switch ('$value'.trim().toLowerCase()) {
  'zero' => TaxClass.zero,
  'exempt' => TaxClass.exempt,
  _ => TaxClass.standard,
};

/// A tax class as the wire carries it, normalised. Unrecognised values become
/// 'standard', for the same reason [toTaxClass] does.
String normalizeTaxClass(Object? value) => toTaxClass(value).wireValue;

class TaxLine {
  const TaxLine({
    required this.price,
    required this.quantity,
    this.taxClass = TaxClass.standard,
  });

  /// Unit price as entered: tax-inclusive or not, per the config.
  final double price;
  final double quantity;
  final TaxClass taxClass;
}

class TaxConfig {
  const TaxConfig({
    required this.standardRatePct,
    required this.pricesIncludeTax,
  });

  /// The store's standard rate as a percentage — 16 for 16%.
  final double standardRatePct;

  /// Prices already contain tax, so it is extracted rather than added.
  final bool pricesIncludeTax;
}

class TaxClassTotal {
  const TaxClassTotal({
    required this.taxClass,
    required this.ratePct,
    required this.net,
    required this.tax,
  });

  final TaxClass taxClass;
  final double ratePct;

  /// Ex-tax value of these goods, after discount.
  final double net;
  final double tax;

  Map<String, dynamic> toJson() => {
    'taxClass': taxClass.wireValue,
    'ratePct': ratePct,
    'net': net,
    'tax': tax,
  };
}

class TaxResult {
  const TaxResult({
    required this.subtotal,
    required this.discount,
    required this.tax,
    required this.total,
    required this.discountAsEntered,
    required this.byClass,
  });

  /// Ex-tax value of the goods before discount. The stored `subtotal`.
  final double subtotal;

  /// Ex-tax value of the discount. The stored `discount`.
  final double discount;
  final double tax;

  /// subtotal − discount + tax. Excludes store credit, which is settlement.
  final double total;

  /// The discount as the customer sees it, in the terms prices are quoted in.
  final double discountAsEntered;
  final List<TaxClassTotal> byClass;

  static const empty = TaxResult(
    subtotal: 0,
    discount: 0,
    tax: 0,
    total: 0,
    discountAsEntered: 0,
    byClass: [],
  );
}

double _round2(double value) {
  if (value.isNaN || value.isInfinite) return 0;
  return ((value + 1e-9) * 100).round() / 100;
}

/// The rate a class attracts. Zero and exempt both attract none.
double rateFor(TaxClass taxClass, double standardRatePct) {
  if (taxClass != TaxClass.standard) return 0;
  final rate = standardRatePct.isFinite ? standardRatePct : 0;
  return (rate < 0 ? 0 : rate) / 100;
}

/// Work out the tax on a basket.
///
/// [discount] is given in whatever terms prices are quoted in — a cashier
/// taking "K100 off" means K100 off what the customer sees. It is spread across
/// the lines in proportion to their value, so a discount on a mixed basket
/// reduces the taxable and the zero-rated parts fairly rather than coming out
/// of one.
TaxResult computeTax(List<TaxLine> lines, double discount, TaxConfig config) {
  final rows = [
    for (final line in lines)
      (
        taxClass: line.taxClass,
        value: () {
          final value = _round2(line.price * line.quantity);
          return value < 0 ? 0.0 : value;
        }(),
      ),
  ];

  final grossValue = rows.fold<double>(0, (sum, row) => sum + row.value);
  // A discount cannot exceed the basket; a negative one is not a discount.
  final entered = discount.isFinite
      ? discount.clamp(0, _round2(grossValue)).toDouble()
      : 0.0;

  final netBefore = <TaxClass, double>{};
  final netAfter = <TaxClass, double>{};

  for (final row in rows) {
    final rate = rateFor(row.taxClass, config.standardRatePct);
    final divisor = config.pricesIncludeTax ? 1 + rate : 1;

    // Proportional share of the discount, in the terms prices are quoted in.
    final share = grossValue > 0 ? (entered * row.value) / grossValue : 0;

    netBefore[row.taxClass] =
        (netBefore[row.taxClass] ?? 0) + row.value / divisor;
    netAfter[row.taxClass] =
        (netAfter[row.taxClass] ?? 0) + (row.value - share) / divisor;
  }

  final byClass = <TaxClassTotal>[
    for (final taxClass in taxClasses)
      if (netBefore.containsKey(taxClass))
        () {
          final ratePct = rateFor(taxClass, config.standardRatePct) * 100;
          final net = _round2(netAfter[taxClass] ?? 0);
          return TaxClassTotal(
            taxClass: taxClass,
            ratePct: ratePct,
            net: net,
            tax: _round2(net * (ratePct / 100)),
          );
        }(),
  ];

  // Everything below is derived from the rounded per-class figures rather than
  // recomputed, so the breakdown printed on a receipt adds up to the tax
  // printed beneath it. A VAT inspector checks exactly that.
  final netAfterTotal = _round2(
    byClass.fold<double>(0, (sum, c) => sum + c.net),
  );
  final subtotal = _round2(
    netBefore.values.fold<double>(0, (sum, value) => sum + value),
  );
  final tax = _round2(byClass.fold<double>(0, (sum, c) => sum + c.tax));

  return TaxResult(
    subtotal: subtotal,
    // Defined as the gap between the two, so `subtotal − discount` is exactly
    // the net that was taxed. Deriving it any other way lets a rounded cent
    // fall between the stored figures and the printed ones.
    discount: _round2(subtotal - netAfterTotal),
    tax: tax,
    total: _round2(netAfterTotal + tax),
    discountAsEntered: _round2(entered),
    byClass: byClass,
  );
}
