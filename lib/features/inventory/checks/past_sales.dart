/// "Was the old cost a mistake?" The same file in both Flutter apps, and the
/// web's `FixPastSales.tsx`.
///
/// A sale keeps the cost it was made at, so that a supplier's price rise does
/// not rewrite last month. When the cost was simply typed wrong, the owner says
/// so here and the past sales, the reports and the books are all put right.
library;

import 'package:flutter/material.dart';

import '../../../core/stock/cost_entry.dart';
import '../../../core/stock/product_checks.dart';
import 'cost_forms.dart' show failText;
import 'sheet_host.dart';
import 'sheet_parts.dart';
import 'stock_desk.dart';

/// Asks only when some sale was rung up at the cost just replaced. Uninvited,
/// so any trouble finding out stays quiet.
Future<void> askAboutPastSales(
  BuildContext context,
  StockDesk desk,
  String productId,
  double replacedCost,
) async {
  final PastCosts data;
  try {
    data = await desk.pastCosts(productId).timeout(const Duration(seconds: 12));
  } catch (_) {
    return;
  }
  bool same(PastCostGroup g) => (g.cost - replacedCost).abs() < 0.006;
  final wrong = _stillWrong(data);
  if (wrong || !data.groups.any(same) || !context.mounted) return;
  await showStockSheet<void>(
    context,
    (_) => PastSalesSheet(
      desk: desk,
      productId: productId,
      data: data,
      replacedCost: replacedCost,
    ),
  );
}

bool _stillWrong(PastCosts d) =>
    costsTooMuch(d.currentCost, d.price) || d.currentCost <= 0;

String _plural(num n, String one) => '${countText(n)} $one${n == 1 ? '' : 's'}';

String _day(DateTime? d) => d == null
    ? ''
    : '${d.day} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.month - 1]}';

class PastSalesSheet extends StatefulWidget {
  const PastSalesSheet({
    super.key,
    required this.desk,
    required this.productId,
    required this.data,
    this.replacedCost,
  });
  final StockDesk desk;
  final String productId;
  final PastCosts data;

  /// The cost just replaced, when that is why this opened.
  final double? replacedCost;

  @override
  State<PastSalesSheet> createState() => _PastSalesSheetState();
}

class _PastSalesSheetState extends State<PastSalesSheet> {
  late final Set<double> _picked = () {
    final d = widget.data, was = widget.replacedCost;
    final match = d.groups.where(
      (g) =>
          was != null ? (g.cost - was).abs() < 0.006 : g.isLoss(d.currentCost),
    );
    final start = match.isNotEmpty
        ? match
        : d.groups.length == 1
        ? d.groups
        : const <PastCostGroup>[];
    return {for (final g in start) g.cost};
  }();
  bool _busy = false;
  String? _error;

  Future<void> _fix() async {
    if (_busy || _picked.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final d = widget.data;
    try {
      await widget.desk.fixPastCosts(
        widget.productId,
        _picked.toList(),
        d.currentCost,
      );
      if (!mounted) return;
      stockNote(
        context,
        'Past sales updated\n'
        '${d.name} now uses ${widget.desk.money(d.currentCost)}. '
        'Your reports are updated.',
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = failText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data, money = widget.desk.money;
    final asking = widget.replacedCost != null;
    final chosen = d.groups.where((g) => _picked.contains(g.cost)).toList();
    double profit(double Function(PastCostGroup g) cost) =>
        chosen.fold(0, (a, g) => a + g.revenue - cost(g) * g.units);
    return SheetFrame(
      title: asking ? 'Fix past sales too?' : 'Fix past sales',
      subtitle: d.name,
      busy: _busy,
      second: asking ? 'No, the price changed' : 'Cancel',
      onSecond: () => Navigator.of(context).maybePop(),
      action: asking ? 'Yes, fix past sales' : 'Fix past sales',
      onAction: chosen.isEmpty ? null : _fix,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            asking
                ? 'Was ${money(widget.replacedCost!)} a mistake? These sales '
                      'were recorded at that cost, so your reports still use it.'
                : 'One now costs ${money(d.currentCost)}. Choose the costs '
                      'that were typed wrong.',
          ),
          const SizedBox(height: 10),
          for (final g in asking ? chosen : d.groups)
            _Group(
              title: g.cost > 0 ? '${money(g.cost)} each' : 'No cost recorded',
              detail:
                  '${countText(g.units, kg: false)} sold in '
                  '${_plural(g.sales, 'sale')}, ${_day(g.from)} to ${_day(g.to)}',
              picked: _picked.contains(g.cost),
              onTap: asking || _busy
                  ? null
                  : () => setState(() {
                      if (!_picked.remove(g.cost)) _picked.add(g.cost);
                    }),
            ),
          if (chosen.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: _Figure(
                    'Profit on them now',
                    profit((g) => g.cost),
                    money,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _Figure(
                    'After the fix',
                    profit((_) => d.currentCost),
                    money,
                  ),
                ),
              ],
            ),
          ],
          Hint(
            'Only the cost changes. What customers paid stays the same.'
            '${d.closedSales > 0 ? ' ${_plural(d.closedSales, 'sale')} in a '
                      'closed period will be left as '
                      '${d.closedSales == 1 ? 'it is' : 'they are'}.' : ''}',
          ),
          ErrorLine(_error),
        ],
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({
    required this.title,
    required this.detail,
    required this.picked,
    this.onTap,
  });
  final String title;
  final String detail;
  final bool picked;

  /// Null shows it without a box to tick.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: onTap,
        leading: onTap == null
            ? null
            : Checkbox(value: picked, onChanged: (_) => onTap!()),
        title: Text(title),
        subtitle: Text(detail),
      ),
    ),
  );
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value, this.money);
  final String label;
  final double value;
  final Money money;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.textTheme.bodySmall),
            Text(
              money(value),
              style: theme.textTheme.titleMedium?.copyWith(
                color: value < 0 ? theme.colorScheme.error : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// On a product's own screen: past sales still show a loss from a cost that
/// has since been corrected. Nothing when there are none.
class PastCostNotice extends StatefulWidget {
  const PastCostNotice({
    super.key,
    required this.desk,
    required this.productId,
  });
  final StockDesk desk;
  final String productId;

  @override
  State<PastCostNotice> createState() => _PastCostNoticeState();
}

class _PastCostNoticeState extends State<PastCostNotice> {
  PastCosts? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    PastCosts? data;
    try {
      data = await widget.desk.pastCosts(widget.productId);
    } catch (_) {
      // Offline: it will be said next time.
    }
    if (mounted) setState(() => _data = data);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (d == null || _stillWrong(d)) return const SizedBox.shrink();
    final loss = d.groups.where((g) => g.isLoss(d.currentCost)).toList();
    if (loss.isEmpty) return const SizedBox.shrink();
    final sales = loss.fold(0, (a, g) => a + g.sales);
    final warm = amber(Theme.of(context).brightness);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: warm.fill,
          border: Border.all(color: warm.line),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_plural(sales, 'past sale')} still '
                '${sales == 1 ? 'uses' : 'use'} the old cost of '
                '${loss.map((g) => widget.desk.money(g.cost)).join(', ')}, '
                'so your reports show a loss.',
              ),
              TextButton(
                onPressed: () async {
                  await showStockSheet<void>(
                    context,
                    (_) => PastSalesSheet(
                      desk: widget.desk,
                      productId: widget.productId,
                      data: d,
                    ),
                  );
                  if (mounted) await _load();
                },
                child: const Text('Fix past sales'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
