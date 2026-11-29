/// Cash amounts a cashier is likely to be handed for a given total.
///
/// Typing the tendered amount is the slowest part of a cash sale, and almost
/// every one of them is either exact or a round note. These are the one-tap
/// answers: the exact total first, then the next note up at each denomination.
///
/// Mirrors the web POS (`salepilot/components/sales/PaymentPanel.tsx`), which
/// rounds up to the next 50 / 100 / 500. The steps here are finer because the
/// desktop till is used for small counter sales too.
library;

const List<double> _steps = [5, 10, 20, 50, 100];

/// Suggested tender amounts for [total], cheapest first.
///
/// Always starts with the exact total, then the next multiple of each
/// denomination above it. Duplicates are dropped (a total of 50 offers 50 once,
/// not four times) and the list is capped at [max] so the row never wraps into
/// a wall of buttons. Returns empty for a total of zero or less — there is
/// nothing to tender.
List<double> quickTenderAmounts(double total, {int max = 4}) {
  if (!total.isFinite || total <= 0) return const [];

  // Round the exact amount to cents so floating-point noise (0.1 + 0.2) can't
  // produce a "quick" amount that is a hair under the total and fails the
  // `cashReceived >= total` check the Charge button makes.
  final exact = (total * 100).ceil() / 100;
  final amounts = <double>[exact];

  for (final step in _steps) {
    if (amounts.length >= max) break;
    final next = (total / step).ceil() * step;
    // `next` equals the total when it is already a round figure — the exact
    // chip covers that, so only genuinely larger notes are added.
    if (next > exact && !amounts.contains(next)) amounts.add(next.toDouble());
  }

  return amounts;
}
