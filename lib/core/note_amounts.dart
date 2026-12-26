/// Notes a customer is likely to hand over for a total, above the exact
/// amount: the nearest round sum, then the next single notes. The web till's
/// rule (`components/sales/PaymentPanel.tsx`), so the same sale offers the
/// same buttons everywhere: K12 gives 15, 20, 50 and K347 gives 350, 500, 1000.
library;

const _notes = <double>[
  5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, //
  10000, 20000, 50000, 100000,
];

List<double> noteAmountsFor(double total) {
  if (!total.isFinite || total <= 0) return const [];
  final rounded = [
    for (final note in _notes) (total / note).ceil() * note,
  ].where((v) => v > total);
  // Nothing rounds up from a total that is a multiple of every note there is.
  if (rounded.isEmpty) return const [];
  final nearest = rounded.reduce((a, b) => a < b ? a : b);
  return [
    nearest,
    ..._notes.where((note) => note > total && note != nearest),
  ].take(3).toList();
}
