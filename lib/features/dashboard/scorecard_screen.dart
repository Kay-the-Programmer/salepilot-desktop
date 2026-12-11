import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/branding.dart';
import '../../core/theme.dart';
import '../../data/models/store_settings.dart';
import '../../shared/currency.dart';
import '../auth/auth_controller.dart';
import '../pos/pos_data_controller.dart';
import 'dashboard_controller.dart';
import 'scorecard_controller.dart';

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
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
          tooltip: 'Back',
        ),
        titleSpacing: 0,
        title: Row(
          children: [
            const SalePilotLogo.icon(size: 26),
            const SizedBox(width: AppTokens.s3),
            Text(name.isEmpty ? 'My figures' : "$name's figures"),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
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
          const _ScorecardFilterBar(),
          Expanded(
            child: async.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => _Message(
                icon: Icons.cloud_off_rounded,
                title: 'Figures not available',
                body: '$e'.replaceFirst('Bad state: ', ''),
              ),
              data: (result) => _Body(result: result, settings: settings),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScorecardFilterBar extends ConsumerWidget {
  const _ScorecardFilterBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final range = ref.watch(dashboardRangeProvider);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(
          horizontal: AppTokens.s5, vertical: AppTokens.s2),
      child: Row(
        children: [
          Icon(Icons.filter_list_rounded,
              size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: AppTokens.s2),
          Text(
            'Period',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: AppTokens.s3),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final r in DashboardRange.values)
                    Padding(
                      padding: const EdgeInsets.only(right: AppTokens.s2),
                      child: ChoiceChip(
                        label: Text(r.label),
                        selected: r == range,
                        onSelected: (_) =>
                            ref.read(dashboardRangeProvider.notifier).state = r,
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
      return const _Message(
        icon: Icons.visibility_off_rounded,
        title: 'Nothing switched on yet',
        body: 'Your shop has not switched any figures on for your role. '
            'Ask the owner.',
      );
    }

    final cards = <Widget>[
      if (s.has('my_sales') && s.mySales != null)
        _Stat(
          label: 'MY SALES',
          value: _money(s.mySales!),
          sub: 'Rung up by you',
          icon: Icons.payments_rounded,
          color: scheme.primary,
          highlight: true,
        ),
      if (s.has('my_transactions') && s.myTransactions != null)
        _Stat(
          label: 'MY TRANSACTIONS',
          value: '${s.myTransactions!.transactions}',
          sub: '${s.myTransactions!.units} '
              '${s.myTransactions!.units == 1 ? 'item' : 'items'} sold',
          icon: Icons.receipt_long_rounded,
          color: scheme.tertiary,
        ),
      if (s.has('my_basket') && s.myBasket != null)
        _Stat(
          label: 'MY AVERAGE SALE',
          value: _money(s.myBasket!),
          sub: 'Per transaction',
          icon: Icons.shopping_basket_rounded,
          color: scheme.secondary,
        ),
      if (s.has('store_takings') && s.storeTakings != null)
        _Stat(
          label: "THE SHOP'S TAKINGS",
          value: _money(s.storeTakings!.revenue),
          sub: '${s.storeTakings!.transactions} transactions, whole shop',
          icon: Icons.storefront_rounded,
          color: scheme.primary,
        ),
      if (s.has('my_credit_given') && s.myCreditGiven != null)
        _Stat(
          label: 'CREDIT I GAVE',
          value: _money(s.myCreditGiven!.outstanding),
          sub: '${s.myCreditGiven!.sales} '
              '${s.myCreditGiven!.sales == 1 ? 'sale' : 'sales'} still owing',
          icon: Icons.schedule_rounded,
          color: scheme.error,
        ),
      if (s.has('my_returns') && s.myReturns != null)
        _Stat(
          label: 'RETURNS I PROCESSED',
          value: '${s.myReturns!.returns}',
          sub: '${_money(s.myReturns!.refunded)} refunded',
          icon: Icons.assignment_return_rounded,
          color: scheme.tertiary,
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
              color: scheme.secondaryContainer.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Row(
              children: [
                Icon(Icons.wifi_off_rounded,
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
          LayoutBuilder(
            builder: (context, c) {
              final columns = c.maxWidth >= 1100
                  ? 4
                  : c.maxWidth >= 760
                      ? 3
                      : 2;
              return GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: columns,
                crossAxisSpacing: AppTokens.s4,
                mainAxisSpacing: AppTokens.s4,
                childAspectRatio: 1.55,
                children: cards,
              );
            },
          ),
        if (trend != null) ...[
          const SizedBox(height: AppTokens.s4),
          _Panel(
            title: 'Against last period',
            child: Row(
              children: [
                Icon(
                  trend.up
                      ? Icons.trending_up_rounded
                      : Icons.trending_down_rounded,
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

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    required this.sub,
    required this.icon,
    required this.color,
    this.highlight = false,
  });

  final String label;
  final String value;
  final String sub;
  final IconData icon;
  final Color color;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppTokens.s4),
      decoration: BoxDecoration(
        color: highlight
            ? color.withValues(alpha: 0.06)
            : scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(
          color: highlight
              ? color.withValues(alpha: 0.25)
              : scheme.outlineVariant,
        ),
        boxShadow: AppTokens.shadowSm(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(height: AppTokens.s3),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: scheme.onSurfaceVariant,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppTokens.s4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        border: Border.all(color: scheme.outlineVariant),
        boxShadow: AppTokens.shadowSm(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppTokens.s3),
          child,
        ],
      ),
    );
  }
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
                        TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppTokens.s3),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: scheme.onSurfaceVariant),
            const SizedBox(height: AppTokens.s3),
            Text(
              title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: AppTokens.s2),
            Text(
              body,
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
