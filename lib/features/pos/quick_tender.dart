/// Cash amounts a cashier is likely to be handed for a given total.
///
/// Typing the tendered amount is the slowest part of a cash sale, and almost
/// every one of them is either exact or a round note. These are the one-tap
/// answers: the exact total first, then the next note up at each denomination.
///
/// The exact total first, then the notes the web till and the phone offer —
/// see `core/note_amounts.dart`.
library;

import '../../core/note_amounts.dart';

/// Suggested tender amounts for [total], cheapest first.
///
/// Always starts with the exact total, and is capped at [max] so the row never
/// wraps into a wall of buttons. Empty for a total of zero or less — there is
/// nothing to tender.
List<double> quickTenderAmounts(double total, {int max = 4}) {
  if (!total.isFinite || total <= 0) return const [];

  // Round the exact amount to cents so floating-point noise (0.1 + 0.2) can't
  // produce a "quick" amount that is a hair under the total and fails the
  // `cashReceived >= total` check the Charge button makes.
  final exact = (total * 100).ceil() / 100;
  return [exact, ...noteAmountsFor(exact)].take(max).toList();
}
