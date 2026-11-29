import '../../data/models/sale.dart';

/// How a sale reads in a list, when the cashier does not have the receipt.
///
/// A receipt code identifies a sale perfectly and helps nobody recognise one. A
/// customer who has lost their copy does not say "68-I5F0WXZ", they say "I
/// bought cooking oil and sugar this morning" — so the list has to be scannable
/// by what was in the bag. The code still earns its place for the customer who
/// *does* have their receipt, but that is what search is for.

/// Quantities are doubles because goods sell by weight; whole numbers must not
/// print as "2.0" on a row a cashier is skimming.
String formatQuantity(double quantity) {
  if (quantity == quantity.roundToDouble()) return quantity.round().toString();
  // Two places is enough for a scale; trailing zeros just add noise.
  return quantity.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

/// The items on a sale, summarised for one line.
///
/// Ordered by line value, not by cart order, for two reasons. The server
/// aggregates carts with `json_agg(DISTINCT …)`, so a sale fetched from another
/// till arrives in no particular order and would summarise differently from the
/// same sale held locally. And when only two names fit, the two worth showing
/// are the ones the customer is most likely to lead with — the big items, not
/// whatever was scanned first.
///
/// Returns an empty string when there is nothing to summarise (a sale fetched
/// without its cart, or a freeform Hustle-mode amount), which the caller shows
/// the receipt code for instead.
String saleItemsSummary(Sale sale, {int maxNames = 2}) {
  final items = sale.cart.where((i) => i.name.trim().isNotEmpty).toList();
  if (items.isEmpty) return '';

  items.sort((a, b) {
    final byValue = (b.price * b.quantity).compareTo(a.price * a.quantity);
    // Ties broken by name so the summary is stable rather than order-dependent.
    return byValue != 0 ? byValue : a.name.compareTo(b.name);
  });

  final shown = items.take(maxNames).map((i) {
    final name = i.name.trim();
    // The count only earns its space when there is more than one.
    return i.quantity > 1 ? '${formatQuantity(i.quantity)}x $name' : name;
  }).join(', ');

  final remaining = items.length - maxNames;
  return remaining > 0 ? '$shown  +$remaining more' : shown;
}

/// Total number of things in the bag, for the cases where that is the clue.
double saleItemCount(Sale sale) =>
    sale.cart.fold<double>(0, (sum, i) => sum + i.quantity);
