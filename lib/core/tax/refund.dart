/// What to give back for returned items, worked out from the sale itself.
///
/// A port of `s-back/src/services/refund.ts`, which the web till mirrors in
/// `salepilot/utils/refund.ts`. The SERVER decides the refund — it ignores the
/// figure the till sends — so this exists for one reason: to show the cashier,
/// and the customer, the same figure that is about to be paid out, and to know
/// in advance whether it is large enough to need a manager.
///
/// The till used to compute a refund as "price x qty + the store's flat tax
/// rate". That added tax to zero-rated and exempt goods, and added it AGAIN on
/// tax-inclusive prices. The desktop till then compounded it by refunding tax
/// in proportion to the stored subtotal, which stopped being the shelf value of
/// the goods once the till began storing an ex-tax subtotal.
///
/// How it is worked out:
///   1. Price every line of the sale with the tax engine, at the tax class it
///      was SOLD under and the standard rate printed on the sale's receipt,
///      inclusive or exclusive as the sale's own figures show.
///   2. Scale those so they add up to what the sale actually charged for goods
///      (its total less any delivery fee). That shares the discount out
///      exactly, in whatever form it was given.
///   3. The refund is the returned quantities' part of that.
/// The last return on a sale takes exactly what is left, so cents of rounding
/// never strand on, or overrun, a sale.
library;

import '../money.dart';
import 'tax_engine.dart';

class SoldLine {
  const SoldLine({
    required this.productId,
    required this.price,
    required this.quantity,
    this.returned = 0,
    this.taxClass = 'standard',
  });

  final String productId;

  /// `price_at_sale`, as entered — inclusive of tax or not.
  final double price;

  /// How many were sold.
  final double quantity;

  /// How many were already given back before this return.
  final double returned;
  final String taxClass;
}

/// One row of the tax breakdown stored on the sale (`sales.tax_breakdown`),
/// which is the server's own `computeTax().byClass` as written at the time of
/// sale.
///
/// The refund rule needs only the standard row's [ratePct] — the rate the sale
/// was actually charged at, which may not be the store's rate today. The
/// receipt needs [net] and [tax] per class as well, to print the split a
/// customer reclaiming tax has to be able to read. Both come off the same
/// stored row, so they are one type with one parser rather than two readers
/// that can drift apart.
class SaleTaxRow {
  const SaleTaxRow({
    required this.taxClass,
    required this.ratePct,
    this.net = 0,
    this.tax = 0,
  });

  /// 'standard', 'zero' or 'exempt'.
  final String taxClass;
  final double ratePct;

  /// Ex-tax value of these goods, after discount. Zero on a row parsed from a
  /// sale raised before the field was stored.
  final double net;

  /// Tax charged on them.
  final double tax;
}

class SaleFigures {
  const SaleFigures({
    required this.subtotal,
    required this.total,
    this.deliveryFee = 0,
    this.taxBreakdown,
    this.alreadyRefunded = 0,
  });

  /// Ex-tax goods value before discount, as stored on the sale.
  final double subtotal;

  /// What was charged.
  final double total;

  /// Part of [total] that is not goods.
  final double deliveryFee;

  /// The sale's stored tax breakdown, when it has one.
  final List<SaleTaxRow>? taxBreakdown;

  /// Already refunded on this sale.
  final double alreadyRefunded;
}

class RefundResult {
  const RefundResult({
    required this.amount,
    required this.tax,
    required this.net,
    this.storeCredit = 0,
  });

  /// The whole refund, store credit included: the figure the server books.
  final double amount;
  final double tax;
  final double net;

  /// The part that goes back to the customer's store credit, on a sale that
  /// was partly paid with it.
  final double storeCredit;

  /// The rest: handed over, taken off what they owe, or spent on an exchange.
  double get handBack => round2(amount - storeCredit);

  static const zero = RefundResult(amount: 0, tax: 0, net: 0);
}

double _num(Object? v) {
  if (v is num) return v.isFinite ? v.toDouble() : 0;
  final parsed = double.tryParse('${v ?? ''}');
  return parsed != null && parsed.isFinite ? parsed : 0;
}

/// The standard rate the sale was charged at, else the store's current one.
///
/// A sale from before a rate change must be refunded at the rate the customer
/// actually paid, not at today's.
double rateOfSale(SaleFigures sale, double storeRatePct) {
  final std = (sale.taxBreakdown ?? const <SaleTaxRow>[])
      .where((r) => r.taxClass == 'standard')
      .toList();
  return std.isEmpty ? _num(storeRatePct) : _num(std.first.ratePct);
}

/// Prices included tax when the stored subtotal (ex-tax) is visibly below the
/// shelf value of what was sold. Exclusive prices make the two equal.
bool pricesIncludedTax(
  List<SoldLine> lines,
  SaleFigures sale,
  double ratePct,
) {
  if (ratePct <= 0) return false;
  if (!lines.any((l) => toTaxClass(l.taxClass) == TaxClass.standard)) {
    return false;
  }
  final gross = lines.fold<double>(
    0,
    (a, l) => a + _num(l.price) * _num(l.quantity),
  );
  return _num(sale.subtotal) < round2(gross) - 0.01;
}

RefundResult computeRefund(
  List<SoldLine> lines,
  List<({String productId, double quantity})> returned,
  SaleFigures sale,
  double storeRatePct,
) {
  final ratePct = rateOfSale(sale, storeRatePct);
  final cfg = TaxConfig(
    standardRatePct: ratePct,
    pricesIncludeTax: pricesIncludedTax(lines, sale, ratePct),
  );

  // Charged-per-unit, tax included, before any discount — for each line.
  final unit = <String, ({double gross, double tax})>{};
  var saleGross = 0.0;
  for (final l in lines) {
    final one = computeTax(
      [
        TaxLine(
          price: _num(l.price),
          quantity: 1,
          taxClass: toTaxClass(l.taxClass),
        ),
      ],
      0,
      cfg,
    );
    unit[l.productId] = (gross: one.total, tax: one.tax);
    saleGross += one.total * _num(l.quantity);
  }

  // Scale to what the goods actually cost the customer (discount included).
  final goodsCharged = _num(sale.total) - _num(sale.deliveryFee);
  final charged = goodsCharged < 0 ? 0.0 : goodsCharged;
  final k = saleGross > 0 ? charged / saleGross : 0.0;

  var amount = 0.0;
  var tax = 0.0;
  for (final r in returned) {
    final u = unit[r.productId];
    final q = _num(r.quantity);
    if (u == null || q <= 0) continue;
    amount += u.gross * q * k;
    tax += u.tax * q * k;
  }
  amount = round2(amount);
  tax = round2(tax);

  // Taking everything still on the sale: give back exactly what is left.
  final remaining = round2(
    _num(sale.total) - _num(sale.deliveryFee) - _num(sale.alreadyRefunded),
  );
  final refundable = remaining < 0 ? 0.0 : remaining;
  final takesAll = lines.every((l) {
    final left = _num(l.quantity) - _num(l.returned);
    final now = returned
        .where((r) => r.productId == l.productId)
        .fold<double>(0, (a, r) => a + _num(r.quantity));
    return now >= left - 0.0001;
  });
  if (takesAll || amount > refundable) {
    tax = amount > 0 ? round2(tax * (refundable / amount)) : 0;
    amount = refundable;
  }
  return RefundResult(amount: amount, tax: tax, net: round2(amount - tax));
}

/// The refund for [returned] off [sale], as the server will work it out.
///
/// A convenience over [computeRefund] for the two places a till asks: the
/// return dialog and the exchange dialog. Both must ask the SAME way, or a
/// customer is quoted one figure for bringing goods back and another for
/// swapping them.
RefundResult refundForSale({
  required List<SoldLine> soldLines,
  required Map<String, double> returnedQuantities,
  required double saleSubtotal,
  /// What the sale charged after store credit; the credit is added back here,
  /// because the server refunds everything the customer paid.
  required double saleTotal,
  double storeCreditUsed = 0,
  required double deliveryFee,
  required double alreadyRefunded,
  required List<SaleTaxRow>? taxBreakdown,
  required double storeRatePct,
}) {
  final returned = [
    for (final entry in returnedQuantities.entries)
      if (entry.value > 0) (productId: entry.key, quantity: entry.value),
  ];
  if (returned.isEmpty) return RefundResult.zero;
  final paid = round2(saleTotal + storeCreditUsed);
  final refund = computeRefund(
    soldLines,
    returned,
    SaleFigures(
      subtotal: saleSubtotal,
      total: paid,
      deliveryFee: deliveryFee,
      taxBreakdown: taxBreakdown,
      alreadyRefunded: alreadyRefunded,
    ),
    storeRatePct,
  );
  if (storeCreditUsed <= 0 || paid <= 0) return refund;
  // In proportion, and never more credit than the sale used (splitRefund in
  // s-back/src/services/refund.ts).
  final before = round2(alreadyRefunded * storeCreditUsed / paid);
  final left = round2(storeCreditUsed - before).clamp(0.0, storeCreditUsed);
  final share = round2(refund.amount * storeCreditUsed / paid);
  return RefundResult(
    amount: refund.amount,
    tax: refund.tax,
    net: refund.net,
    storeCredit: share < left ? share : left,
  );
}
