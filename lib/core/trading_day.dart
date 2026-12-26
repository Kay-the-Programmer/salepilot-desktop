/// The shop's TRADING day — the same rule as the web's `utils/businessDay.ts`
/// and the server's `utils/businessTime.ts`.
///
/// A bar trades past midnight. With plain calendar days its 01:30 sales were
/// counted with the next afternoon's shift. A shop sets the hour its day
/// starts (0–11; 0 is the calendar day); when it never chose, a restaurant,
/// bar or cafe gets 06:00 and a retail shop midnight.
///
/// The server applies the hour itself to the plain dates it is sent, so what
/// an app must get right is WHICH date it calls today.
library;

const defaultHospitalityDayStartHour = 6;

/// The hour in force, from the stored setting.
int dayStartHourFrom(Object? stored, {required bool hospitality}) {
  if (stored == null) return hospitality ? defaultHospitalityDayStartHour : 0;
  final n = double.tryParse('$stored')?.floor() ?? 0;
  return n >= 0 && n <= 11 ? n : 0;
}

/// The date of the trading day [moment] falls in, as a local midnight.
DateTime tradingDayOf(DateTime moment, int startHour) {
  final t = moment.toLocal().subtract(Duration(hours: startHour));
  return DateTime(t.year, t.month, t.day);
}

/// The instant the trading day dated [day] opens.
DateTime tradingDayStart(DateTime day, int startHour) =>
    DateTime(day.year, day.month, day.day, startHour);

/// The instant the trading day dated [day] is over: the next one's opening.
DateTime tradingDayEnd(DateTime day, int startHour) =>
    DateTime(day.year, day.month, day.day + 1, startHour);
