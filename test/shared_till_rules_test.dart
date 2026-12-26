import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/core/note_amounts.dart';
import 'package:salepilot_desktop/core/sale_date.dart';
import 'package:salepilot_desktop/core/trading_day.dart';

/// Rules the phone, the Windows till and the web must agree on. This file is
/// the same in both Flutter apps, so a change made in one alone shows up.
void main() {
  group('the trading day', () {
    test('late-night sales belong to the evening before', () {
      expect(tradingDayOf(DateTime(2026, 12, 26, 1, 30), 6), DateTime(2026, 12, 25));
      expect(tradingDayOf(DateTime(2026, 12, 26, 6), 6), DateTime(2026, 12, 26));
      expect(tradingDayOf(DateTime(2026, 12, 26, 1, 30), 0), DateTime(2026, 12, 26));
    });

    test('runs from the opening hour to the next opening hour', () {
      final day = DateTime(2026, 12, 31);
      expect(tradingDayStart(day, 6), DateTime(2026, 12, 31, 6));
      expect(tradingDayEnd(day, 6), DateTime(2027, 1, 1, 6));
    });

    test('a restaurant that never chose gets 06:00, a shop midnight', () {
      expect(dayStartHourFrom(null, hospitality: true), 6);
      expect(dayStartHourFrom(null, hospitality: false), 0);
      expect(dayStartHourFrom(0, hospitality: true), 0);
      expect(dayStartHourFrom('4', hospitality: false), 4);
      expect(dayStartHourFrom(15, hospitality: false), 0);
    });
  });

  group('a sale typed up later', () {
    final now = DateTime(2026, 12, 26, 9, 15);

    test('is stamped at midday on its own date, in UTC', () {
      final stamp = saleTimestampFor(DateTime(2026, 12, 20), now: now);
      expect(stamp, endsWith('Z'));
      expect(DateTime.parse(stamp).toLocal(), DateTime(2026, 12, 20, 12));
    });

    test('and one made now carries the time it is', () {
      expect(DateTime.parse(saleTimestampFor(null, now: now)).toLocal(), now);
    });

    test('a cashier reaches back 13 days, a manager years', () {
      expect(earliestSaleDate(cashier: true, now: now), DateTime(2026, 12, 13));
      expect(earliestSaleDate(cashier: false, now: now), DateTime(2023, 12, 27));
    });

    test('picking today is the same as picking nothing', () {
      expect(saleDateOrToday(DateTime(2026, 12, 26), now: now), isNull);
      expect(saleDateOrToday(DateTime(2026, 12, 25), now: now), DateTime(2026, 12, 25));
    });
  });

  group('quick cash', () {
    test('the nearest round sum, then the next notes', () {
      expect(noteAmountsFor(12), [15, 20, 50]);
      expect(noteAmountsFor(30), [40, 50, 100]);
      expect(noteAmountsFor(347), [350, 500, 1000]);
    });

    test('never the exact total, and nothing for nothing', () {
      expect(noteAmountsFor(100), [200, 500, 1000]);
      expect(noteAmountsFor(0), isEmpty);
      expect(noteAmountsFor(100000), isEmpty);
    });
  });
}
