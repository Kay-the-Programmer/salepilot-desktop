/// Typing up a sale that happened on an earlier day — the web till's rule.
library;

/// The timestamp a sale carries, in UTC and marked as such.
///
/// [day] is the date chosen at the till, or null for now. A backdated sale is
/// stamped at midday on its date: far enough from either midnight that the
/// shop's day and the stored UTC instant cannot land on different dates.
String saleTimestampFor(DateTime? day, {DateTime? now}) {
  final at = day == null
      ? (now ?? DateTime.now())
      : DateTime(day.year, day.month, day.day, 12);
  return at.toUtc().toIso8601String();
}

/// The earliest date the server will take. A cashier's sale may be up to 14
/// days old; typing up older paper books is a manager's job.
DateTime earliestSaleDate({required bool cashier, DateTime? now}) {
  final t = now ?? DateTime.now();
  return cashier
      ? DateTime(t.year, t.month, t.day - 13)
      : DateTime(t.year - 3, t.month, t.day + 1);
}

/// What the till keeps for a picked date: null when it is simply today.
DateTime? saleDateOrToday(DateTime picked, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final today =
      picked.year == t.year && picked.month == t.month && picked.day == t.day;
  return today ? null : DateTime(picked.year, picked.month, picked.day);
}
