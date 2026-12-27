/// The cost of ONE, however the shop buys it.
///
/// Shops buy beer by the crate and sell it by the bottle, and the commonest
/// mistake was the crate's price typed as the cost of one bottle. These are
/// the rules every cost field shares: a port of the web's
/// `utils/costEntry.ts`, and the same file in both Flutter apps.
library;

/// What was typed, or 0. A comma is a decimal point, as phones type it.
double readNumber(Object? value) {
  if (value is num) return value.isFinite ? value.toDouble() : 0;
  final n = double.tryParse('${value ?? ''}'.trim().replaceAll(',', '.'));
  return n != null && n.isFinite ? n : 0;
}

/// A figure as a person types it: 12, not 12.0, and 8.3333 when it is that.
String plainNumber(num value) {
  if (value == value.roundToDouble()) return value.toStringAsFixed(0);
  return value
      .toStringAsFixed(4)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

/// What one costs out of a crate, or 0 until both numbers make sense.
double unitCostOf(Object? cratePrice, Object? perCrate) {
  final price = readNumber(cratePrice);
  final units = readNumber(perCrate).floor();
  return price > 0 && units > 1 ? (price / units * 10000).round() / 10000 : 0;
}

/// One costs more than it sells for: nearly always a crate's price in the
/// wrong box.
bool costsTooMuch(num cost, num sellingPrice) =>
    sellingPrice > 0 && cost > sellingPrice + 0.004;

/// Was this cost worked out from the saved crate price? A cost typed or
/// received since then no longer matches it, and showing the old crate price
/// as the source of the new cost would be wrong.
bool costCameFromCrate({
  required num cratePrice,
  required num perCrate,
  required num cost,
}) {
  final each = unitCostOf(cratePrice, perCrate);
  final slack = each * 0.02 > 0.01 ? each * 0.02 : 0.01;
  return each > 0 && (each - cost).abs() <= slack;
}

/// What is missing from a half-filled crate, in the owner's words; null when
/// fine.
String? crateProblem(Object? cratePrice, Object? perCrate) {
  final price = readNumber(cratePrice) > 0;
  final units = readNumber(perCrate) >= 2;
  if (price == units) return null;
  return price
      ? 'Enter how many are in one crate, so the cost of one can be worked out.'
      : 'Enter the price of the whole crate, or switch to "One at a time".';
}
