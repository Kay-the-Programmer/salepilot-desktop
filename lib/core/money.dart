/// Rounding an amount to the cent: the ONE place it is done.
///
/// The same rule as the server (`s-back/src/utils/money.ts`), to the last
/// digit. The apps used to nudge every amount up by a hair more than the server
/// does, so a figure sitting on half a cent was quoted one cent higher than the
/// server booked it (K2.175: K2.18 on the till, K2.17 in the books).
///
/// Kept identical in the phone app and the Windows till.
library;

const _epsilon = 2.220446049250313e-16;

/// To the nearest cent. Anything that is not a number counts as nothing.
double round2(num amount) {
  if (!amount.isFinite) return 0;
  final cents = (amount + _epsilon) * 100;
  // Half a cent goes up, below zero as well, as it does on the server.
  final whole = cents - cents.truncateToDouble() == -0.5
      ? cents.ceilToDouble()
      : cents.roundToDouble();
  return whole / 100;
}

/// The share of a sale that was kept after refunds, 0 to 1.
///
/// Measured against what the goods cost the customer, which is what a refund is
/// worked out on: what was charged, with the part paid in store credit put
/// back, less the delivery fee.
double keptShare({
  required double charged,
  required double storeCreditUsed,
  required double deliveryFee,
  required double refunded,
}) {
  final goods = charged + storeCreditUsed - deliveryFee;
  if (refunded <= 0 || goods <= 0) return 1;
  return (1 - refunded / goods).clamp(0.0, 1.0);
}
