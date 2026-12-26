import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:printing/printing.dart';

import '../../core/theme.dart';
import '../../core/trading_day.dart';
import '../../data/models/store_settings.dart';
import '../../shared/currency.dart';
import '../auth/auth_controller.dart';
import '../dashboard/dashboard_screen.dart';
import '../dashboard/scorecard_screen.dart';
import '../pos/pos_data_controller.dart';
import 'report_dashboard.dart';
import 'report_pdf_builder.dart';
import '../../core/responsive.dart';
import '../../shared/app_ui.dart';

/// The periods a report covers — the phone's `ReportRange`, label for label
/// and day for day, so "This Week" is the same seven days everywhere.
enum ReportRange { today, week, month, lastMonth, quarter, year, all }

extension ReportRangeX on ReportRange {
  String get label => switch (this) {
        ReportRange.today => 'Today',
        ReportRange.week => 'This Week',
        ReportRange.month => 'This Month',
        ReportRange.lastMonth => 'Last Month',
        ReportRange.quarter => 'This Quarter',
        ReportRange.year => 'This Year',
        ReportRange.all => 'All Time',
      };

  DateTime startOf(DateTime today) => switch (this) {
        ReportRange.today => DateTime(today.year, today.month, today.day),
        ReportRange.week => today.subtract(const Duration(days: 6)),
        ReportRange.month => DateTime(today.year, today.month, 1),
        ReportRange.lastMonth => DateTime(today.year, today.month - 1, 1),
        ReportRange.quarter => DateTime(today.year, (today.month - 1) ~/ 3 * 3 + 1, 1),
        ReportRange.year => DateTime(today.year, 1, 1),
        ReportRange.all => DateTime(2000, 1, 1),
      };

  /// A complete month ends on its last day, not today.
  DateTime endOf(DateTime today) =>
      this == ReportRange.lastMonth ? DateTime(today.year, today.month, 0) : today;
}

String reportDay(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

final reportRangeProvider = StateProvider<ReportRange>((ref) => ReportRange.week);

final reportDashboardProvider = FutureProvider.autoDispose<ReportDashboard>((ref) async {
  final range = ref.watch(reportRangeProvider);
  // The trading day, not the calendar one: at 01:30 a bar is still on last night.
  final now = tradingDayOf(
    DateTime.now(),
    ref.watch(posDataProvider.select((s) => s.settings?.dayStartHour ?? 0)),
  );
  final res = await ref.read(apiClientProvider).get('/reports/dashboard', query: {
    'startDate': reportDay(range.startOf(now)),
    'endDate': reportDay(range.endOf(now)),
  });
  return ReportDashboard.fromJson(Map<String, dynamic>.from(res as Map));
});

/// Reports: the shop's figures for a period, from the server — the same
/// numbers, words and printout as the phone's Reports and the web dashboard.
/// A cashier gets their own figures instead.
class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authStateProvider).session?.user;
    if (!(user?.canReadDashboard ?? false)) return const ScorecardScreen();

    final scheme = Theme.of(context).colorScheme;
    final range = ref.watch(reportRangeProvider);
    final data = ref.watch(reportDashboardProvider);
    final settings = ref.watch(posDataProvider.select((s) => s.settings)) ?? StoreSettings();
    String money(double v) => formatCurrency(v, settings);

    Future<void> print() async {
      final d = data.valueOrNull;
      if (d == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Report data not loaded yet.')));
        return;
      }
      final now = tradingDayOf(DateTime.now(), settings.dayStartHour);
      final doc = buildReportPdf(
        settings: settings,
        dashboard: d,
        dateRange: '${reportDay(range.startOf(now))} to ${reportDay(range.endOf(now))}',
      );
      await Printing.layoutPdf(onLayout: (_) => doc.save());
    }

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: AppTokens.s5,
        title: const Text('Reports'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DashboardScreen())),
            child: const Text('This till only'),
          ),
          const SizedBox(width: AppTokens.s2),
          OutlinedButton.icon(onPressed: print, icon: const Icon(Symbols.print_rounded, size: 18), label: const Text('Print')),
          const SizedBox(width: AppTokens.s4),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppTokens.s4),
              child: FilterPills<ReportRange>(
                options: {for (final r in ReportRange.values) r: r.label},
                value: range,
                onChanged: (r) => ref.read(reportRangeProvider.notifier).state = r,
              ),
            ),
          ),
          Expanded(
            child: data.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => EmptyState(
                icon: Symbols.cloud_off_rounded,
                title: 'Could not reach the server',
                message: 'These figures cover the whole shop, so they need the internet. '
                    'This till only works offline.',
                action: FilledButton(
                  onPressed: () => ref.invalidate(reportDashboardProvider),
                  child: const Text('Try again'),
                ),
              ),
              data: (d) => ListView(
                padding: const EdgeInsets.all(AppTokens.s5),
                children: [
                  ResponsiveCardGrid(
                    columnsForWidth: (w) => w >= 720 ? 4 : 2,
                    children: [
                      StatTile(label: 'Total Revenue', value: money(d.totalRevenue)),
                      StatTile(
                        label: 'Net Profit',
                        value: money(d.totalProfit),
                        alert: d.totalProfit < 0 ? scheme.error : null,
                      ),
                      StatTile(label: 'Transactions', value: '${d.totalTransactions}'),
                      StatTile(label: 'Avg. Order Value', value: money(d.averageOrderValue)),
                      StatTile(label: 'Cash Inflow', value: money(d.cashInflow)),
                      StatTile(label: 'Cash Outflow', value: money(d.cashOutflow)),
                      StatTile(label: 'Expenses', value: money(d.totalExpenses)),
                      StatTile(label: 'Gross Margin', value: '${d.grossMargin.toStringAsFixed(1)}%'),
                    ],
                  ),
                  const SizedBox(height: AppTokens.s6),
                  const SectionLabel('Top Products'),
                  const SizedBox(height: AppTokens.s2),
                  if (d.topProducts.isEmpty)
                    Text('No sales in this period.', style: TextStyle(color: scheme.onSurfaceVariant))
                  else
                    AppCard(
                      padding: const EdgeInsets.symmetric(horizontal: AppTokens.s2, vertical: AppTokens.s2),
                      child: Column(
                        children: [
                          for (final p in d.topProducts.take(10))
                            AppRow(
                              title: p.name,
                              subtitle: Text('${p.totalSold % 1 == 0 ? p.totalSold.toInt() : p.totalSold} sold'),
                              value: money(p.totalRevenue),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
