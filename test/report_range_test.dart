import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/features/reports/reports_screen.dart';

/// The same periods, labels and days as the phone's ReportsState.
void main() {
  final today = DateTime(2026, 12, 26);
  test('labels match the phone', () {
    expect(ReportRange.values.map((r) => r.label),
        ['Today', 'This Week', 'This Month', 'Last Month', 'This Quarter', 'This Year', 'All Time']);
  });
  test('days match the phone', () {
    expect(reportDay(ReportRange.week.startOf(today)), '2026-12-20');
    expect(reportDay(ReportRange.month.startOf(today)), '2026-12-01');
    expect(reportDay(ReportRange.lastMonth.startOf(today)), '2026-11-01');
    expect(reportDay(ReportRange.lastMonth.endOf(today)), '2026-11-30');
    expect(reportDay(ReportRange.quarter.startOf(today)), '2026-10-01');
    expect(reportDay(ReportRange.today.endOf(today)), '2026-12-26');
  });
}
