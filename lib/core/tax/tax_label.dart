import '../../data/models/store_settings.dart';

/// How to name the tax line on a receipt, a bill or the till's summary.
///
/// A rate is only stated when the whole basket actually carried it. Once
/// products can be zero-rated or exempt, "Tax (16%)" on a mixed basket is a
/// false statement on a document a customer may hand to their own accountant —
/// the figure beside it is right, the rate is not.
///
/// With tax-inclusive prices the wording changes too: nothing was added at the
/// till, so the line says what the marked price already contained rather than
/// implying something was charged on top.
///
/// Mirrors `taxLabel` in `salepilot/utils/receiptEscPos.ts` and
/// `receiptTaxLabel` in the Android app's `core/printing/receipt_esc_pos.dart`.
/// [netOfGoods] is the ex-tax value actually taxed (subtotal − discount) and
/// [tax] is what the engine worked out for it.
String taxLineLabel({
  required double netOfGoods,
  required double tax,
  required StoreSettings settings,
}) {
  final rate = settings.taxRate;
  // What the tax WOULD be if every line were standard-rated. When that matches
  // what was actually charged, one rate describes the whole basket and may be
  // printed; when it does not, the basket was mixed and the rate is omitted.
  final atStandardRate = (netOfGoods * rate).round() / 100;
  final wholeBasketAtStandardRate = (atStandardRate - tax).abs() < 0.02;

  final name = settings.pricesIncludeTax ? 'Includes tax' : settings.taxName;
  return wholeBasketAtStandardRate && rate > 0
      ? '$name (${_trimRate(rate)}%)'
      : name;
}

/// A rate as a shopkeeper writes it: 16, not 16.00; 16.5, not 16.50.
String _trimRate(double rate) {
  if (rate == rate.roundToDouble()) return rate.toStringAsFixed(0);
  return rate
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}
