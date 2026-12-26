import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme.dart';
import '../../data/models/store_settings.dart';
import '../../shared/currency.dart';
import '../auth/auth_controller.dart';
import '../pos/pos_data_controller.dart';
import 'scorecard_controller.dart';
import '../../core/responsive.dart';
import '../../shared/app_ui.dart';
import 'dashboard_screen.dart';

/// How long ago a cached scorecard was fetched, in words.
///
/// Exported so the staleness banner can be checked without building a screen.
String scorecardAsOfLabel(DateTime at, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(at);
  if (d.inMinutes < 2) return 'a moment ago';
  if (d.inMinutes < 60) return '${d.inMinutes} minutes ago';
  if (d.inHours < 24) {
    return '${d.inHours} ${d.inHours == 1 ? 'hour' : 'hours'} ago';
  }
  return '${d.inDays} ${d.inDays == 1 ? 'day' : 'days'} ago';
}

/// What a cashier sees where the owner sees the Dashboard.
///
/// This screen exists because of a leak particular to Windows. The web and the
/// phone ask the server for the shop's dashboard and are refused; this app
/// COMPUTES its dashboard from the local database and, when the server refuses
/// the store-wide totals, quietly falls back to those local figures. So a
/// cashier at a Windows till was shown the shop's revenue, profit and margin —
/// not through a hole in the server, but because nothing here ever asked
/// whether they should see it.
///
/// Every number below comes from `GET /reports/scorecard`, and the server
/// decides which cards this role may see and which the owner has switched on.
/// There is no local arithmetic on this screen, and no cost or profit field on
/// the model it reads.
class ScorecardScreen extends ConsumerWidget {
  const ScorecardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final async = ref.watch(scorecardProvider);
    final settings =
        ref.watch(posDataProvider.select((s) => s.settings)) ?? StoreSettings();
    final name =
        ref.watch(authStateProvider).session?.user.name.split(' ').first ?? '';

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: Navigator.of(context).canPop()
            ? IconButton(
                icon: const Icon(Symbols.arrow_back_rounded),
                onPressed: () => Navigator.of(context).pop(),
                tooltip: 'Back',
              )
            : null,
        titleSpacing: Navigator.of(context).canPop() ? 0 : AppTokens.s5,
        title: Text(name.isEmpty ? 'My figures' : "$name's figures"),
        actions: [
          IconButton(
            icon: const Icon(Symbols.refresh_rounded),
            tooltip: 'Refresh',
            onPressed: () => ref.invalidate(scorecardProvider),
          ),
          const SizedBox(width: AppTokens.s2),
        ],
      ),
      body: Column(
        children: [
          // The same period bar the dashboard uses, off the same provider, so
          // a cashier's "Last 7 days" is the owner's "Last 7 days".
          const PeriodPills(),
          Expanded(
            child: async.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => EmptyState(
                icon: Symbols.cloud_off_rounded,
                title: 'Figures not available',
                message: '$e'.replaceFirst('Bad state: ', ''),
              ),
              data: (result) => _Body(result: result, settings: settings),
            ),
          ),
        ],
      ),
    );
  }
}



class _Body extends StatelessWidget {
  const _Body({required this.result, required this.settings});

  final ScorecardResult result;
  final StoreSettings settings;

  String _money(double v) => formatCurrency(v, settings);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = result.scorecard;

    if (s.isEmpty) {
      return const EmptyState(
        icon: Symbols.visibility_off_rounded,
        title: 'Nothing switched on yet',
        message: 'Your shop has not switched any figures on for your role. '
            'Ask the owner.',
      );
    }

    final cards = <Widget>[
      if (s.has('my_sales') && s.mySales != null)
        StatTile(
          label: 'My sales',
          value: _money(s.mySales!),
          sub: 'Rung up by you',
        ),
      if (s.has('my_transactions') && s.myTransactions != null)
        StatTile(
          label: 'My transactions',
          value: '${s.myTransactions!.transactions}',
          sub: '${s.myTransactions!.units} '
              '${s.myTransactions!.units == 1 ? 'item' : 'items'} sold',
        ),
      if (s.has('my_basket') && s.myBasket != null)
        StatTile(
          label: 'My average sale',
          value: _money(s.myBasket!),
          sub: 'Per transaction',
        ),
      if (s.has('store_takings') && s.storeTakings != null)
        StatTile(
          label: "The shop's takings",
          value: _money(s.storeTakings!.revenue),
          sub: '${s.storeTakings!.transactions} transactions, whole shop',
        ),
      if (s.has('my_credit_given') && s.myCreditGiven != null)
        StatTile(
          label: 'Credit I gave',
          value: _money(s.myCreditGiven!.outstanding),
          sub: '${s.myCreditGiven!.sales} '
              '${s.myCreditGiven!.sales == 1 ? 'sale' : 'sales'} still owing',
        ),
      if (s.has('my_returns') && s.myReturns != null)
        StatTile(
          label: 'Returns I processed',
          value: '${s.myReturns!.returns}',
          sub: '${_money(s.myReturns!.refunded)} refunded',
        ),
    ];

    final trend = s.has('my_trend') ? s.myTrend : null;

    return ListView(
      padding: const EdgeInsets.all(AppTokens.s5),
      children: [
        if (result.isStale)
          Container(
            margin: const EdgeInsets.only(bottom: AppTokens.s4),
            padding: const EdgeInsets.all(AppTokens.s3),
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
            ),
            child: Row(
              children: [
                Icon(Symbols.wifi_off_rounded,
                    size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: AppTokens.s3),
                Expanded(
                  child: Text(
                    'No connection, so these are as of '
                    '${scorecardAsOfLabel(result.asOf!)}.',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (cards.isNotEmpty)
          ResponsiveCardGrid(
            columnsForWidth: (w) => w >= 700 ? 3 : 2,
            children: cards,
          ),
        if (trend != null) ...[
          const SizedBox(height: AppTokens.s4),
          _Panel(
            title: 'Against last period',
            child: Row(
              children: [
                Icon(
                  trend.up
                      ? Symbols.trending_up_rounded
                      : Symbols.trending_down_rounded,
                  size: 20,
                  color: trend.up ? scheme.primary : scheme.error,
                ),
                const SizedBox(width: AppTokens.s3),
                Expanded(
                  child: Text(
                    trend.revenuePct == null
                        ? 'No earlier period to compare with yet.'
                        : '${trend.revenuePct!.abs().toStringAsFixed(0)}% '
                            '${trend.up ? 'up on' : 'down on'} '
                            '${_money(trend.previousRevenue)}',
                  ),
                ),
              ],
            ),
          ),
        ],
        if (s.has('my_top_items') && s.myTopItems.isNotEmpty) ...[
          const SizedBox(height: AppTokens.s4),
          _Panel(
            title: 'My top items',
            child: Column(
              children: [
                // Units, never value: what this answers is what is moving
                // through their hands, not what it earns the shop.
                for (final item in s.myTopItems)
                  _Row(item.name, '${item.units} sold'),
              ],
            ),
          ),
        ],
        if (s.has('my_payment_mix') && s.myPaymentMix.isNotEmpty) ...[
          const SizedBox(height: AppTokens.s4),
          _Panel(
            title: 'My payment mix',
            child: Column(
              children: [
                for (final p in s.myPaymentMix)
                  _Row(
                    p.label,
                    _money(p.amount),
                    sub: '${p.count} '
                        '${p.count == 1 ? 'payment' : 'payments'}',
                  ),
              ],
            ),
          ),
        ],
        if (s.has('low_stock') && s.lowStock != null) ...[
          const SizedBox(height: AppTokens.s4),
          _Panel(
            title: 'Running low',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.lowStock!.count == 0
                      ? 'All stocked up.'
                      : '${s.lowStock!.count} '
                          '${s.lowStock!.count == 1 ? 'item' : 'items'} at or '
                          'below the reorder point'
                          '${s.lowStock!.outOfStock > 0 ? ', ${s.lowStock!.outOfStock} already out' : ''}.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                // Names and counts only — no cost, no value. Enough to stop
                // promising stock that is not there.
                for (final item in s.lowStock!.items)
                  _Row(item.name, '${item.stock.toStringAsFixed(0)} left'),
              ],
            ),
          ),
        ],
      ],
    );
  }
}



class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [SectionLabel(title), const SizedBox(height: AppTokens.s2), child],
        ),
      );
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.sub});
  final String label;
  final String value;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label),
                if (sub != null)
                  Text(
                    sub!,
                    style:
                        TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppTokens.s3),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}


