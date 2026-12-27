import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../app_providers.dart';
import '../../core/theme.dart';
import '../../core/stock/product_checks.dart';
import '../../data/db/app_database.dart';
import '../../data/repositories/stock_take_repository.dart';
import '../../shared/tap_guard.dart';
import '../../shared/app_ui.dart';
import '../../shared/toast.dart';
import 'checks/sheet_parts.dart' show numbersOnly;
import 'checks/till_stock_desk.dart';

/// Stock take (cycle count) screen.
///
/// One in-progress session lives in the local DB at a time. The user can
/// pause and resume — closing this screen and reopening the app preserves
/// state. Finalize converts each variance into a stock adjustment via the
/// regular offline-first pipeline.
class StockTakeScreen extends ConsumerStatefulWidget {
  const StockTakeScreen({super.key});

  @override
  ConsumerState<StockTakeScreen> createState() => _StockTakeScreenState();
}

class _StockTakeScreenState extends ConsumerState<StockTakeScreen>
    with TapGuard {
  final _searchCtrl = TextEditingController();
  String _query = '';
  bool _onlyUncounted = false;
  bool _busy = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final itemsAsync = ref.watch(stockTakeItemsProvider);

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Symbols.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
          tooltip: 'Back',
        ),
        titleSpacing: 0,
        title: const Text('Stock take'),
        actions: [
          // "Discard session" — only useful when one is in progress.
          itemsAsync.when(
            data: (list) => list.isEmpty
                ? const SizedBox.shrink()
                : TextButton.icon(
                    icon: const Icon(Symbols.close_rounded, size: 16),
                    label: const Text('Discard'),
                    onPressed: _busy ? null : _confirmDiscard,
                  ),
            loading: () => const SizedBox.shrink(),
            error: (_, _) => const SizedBox.shrink(),
          ),
          const SizedBox(width: AppTokens.s4),
        ],
      ),
      body: itemsAsync.when(
        data: (list) => list.isEmpty ? _startState(scheme) : _activeSession(scheme, list),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => EmptyState(icon: Symbols.error_rounded, title: 'Could not open the stock take', message: '$e'),
      ),
    );
  }

  // ──────────────────────────────────────────────────────────────────────
  // Empty / start state
  // ──────────────────────────────────────────────────────────────────────
  Widget _startState(ColorScheme scheme) => EmptyState(
        icon: Symbols.checklist_rounded,
        title: 'Count your stock',
        message: 'Count what is on the shelf, and SalePilot corrects what is different. '
            'You can stop and carry on later. Products added after you start '
            'wait for the next count.',
        action: FilledButton(
          onPressed: _busy ? null : _start,
          child: const Text('Start counting'),
        ),
      );

  Future<void> _start() async {
    // Two clicks used to open two stock takes.
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(stockTakeRepositoryProvider).start();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ──────────────────────────────────────────────────────────────────────
  // Active session UI
  // ──────────────────────────────────────────────────────────────────────
  Widget _activeSession(ColorScheme scheme, List<StockTakeItemRow> all) {
    final live = {
      for (final p in ref.watch(checkItemsProvider).valueOrNull ?? const <CheckItem>[])
        p.id: p.stock,
    };
    final counted = all.where((i) => i.countedQty != null).length;
    final variance = all.where((i) =>
        i.countedQty != null && _differs(i)).length;
    final total = all.length;

    // Apply filters
    final q = _query.trim().toLowerCase();
    final filtered = all.where((i) {
      if (_onlyUncounted && i.countedQty != null) return false;
      if (q.isNotEmpty) {
        return i.productName.toLowerCase().contains(q) ||
            i.productSku.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return Column(
      children: [
        _progressHeader(scheme, counted: counted, total: total, variance: variance),
        // Toolbar: search + filter toggle
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTokens.s5, 0, AppTokens.s5, AppTokens.s3,
          ),
          child: Row(
            children: [
              Expanded(child: AppSearchField(
                  controller: _searchCtrl,
                  hint: 'Search by name or SKU',
                  onChanged: (v) => setState(() => _query = v),
                )),
              const SizedBox(width: AppTokens.s3),
              FilterChip(
                selected: _onlyUncounted,
                label: const Text('Not counted yet'),
                onSelected: (v) => setState(() => _onlyUncounted = v),
              ),
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? _filteredEmpty(scheme)
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(
                    AppTokens.s5, 0, AppTokens.s5, AppTokens.s5,
                  ),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox.shrink(),
                  itemBuilder: (_, i) => _ItemRow(
                    // Without this a half-typed count stays with the POSITION
                    // when the list is searched, and lands on another product.
                    key: ValueKey(filtered[i].productId),
                    item: filtered[i],
                    live: live[filtered[i].productId],
                    onChanged: (counted) => ref
                        .read(stockTakeRepositoryProvider)
                        .recordCount(filtered[i].productId, counted),
                    onClear: () => ref
                        .read(stockTakeRepositoryProvider)
                        .clearCount(filtered[i].productId),
                  ),
                ),
        ),
        _finalizeBar(scheme, variance: variance, total: total, countedCount: counted),
      ],
    );
  }

  Widget _progressHeader(
    ColorScheme scheme, {
    required int counted,
    required int total,
    required int variance,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppTokens.s5, AppTokens.s3, AppTokens.s5, AppTokens.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(
              text: '$counted of $total counted',
              style: Theme.of(context).textTheme.titleMedium,
              children: [
                if (variance > 0)
                  TextSpan(
                    text: '  ·  $variance different',
                    style: TextStyle(color: StatusChip.readable(AppTokens.brandWarning, scheme.brightness)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppTokens.s3),
          LinearProgressIndicator(value: total == 0 ? 0 : counted / total),
        ],
      ),
    );
  }



  Widget _filteredEmpty(ColorScheme scheme) => _onlyUncounted && _query.trim().isEmpty
      ? const EmptyState(icon: Symbols.check_circle_rounded, title: 'Everything is counted')
      : const EmptyState(icon: Symbols.search_off_rounded, title: 'No products match');

  Widget _finalizeBar(
    ColorScheme scheme, {
    required int variance,
    required int total,
    required int countedCount,
  }) {
    final canFinalize = countedCount > 0 && !_busy;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.s5, AppTokens.s3, AppTokens.s5, AppTokens.s4,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              variance == 0
                  ? 'Nothing is different so far.'
                  : 'Finishing corrects $variance product${variance == 1 ? '' : 's'}.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 14),
            ),
          ),
          const SizedBox(width: AppTokens.s3),
          FilledButton(
            onPressed: canFinalize ? _confirmFinalize : null,
            child: _busy ? const BusyDot() : const Text('Finish stock take'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDiscard() =>
      guard(_confirmDiscardGuarded, tag: 'discard');

  Future<void> _confirmDiscardGuarded() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard stock take?'),
        content: const Text(
          'All counts entered so far will be lost. '
          'You can\'t undo this.',
        ),
        actions: [
          TextButton(
            onPressed: () => popOnce(ctx, false),
            child: const Text('Keep counting'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTokens.brandDanger,
            ),
            onPressed: () => popOnce(ctx, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(stockTakeRepositoryProvider).cancel();
  }

  /// Guarded: the preview dialog is awaited before anything is applied, so a
  /// double-click used to stack two confirmations and apply the counts twice.
  Future<void> _confirmFinalize() =>
      guard(_confirmFinalizeGuarded, tag: 'finalize');

  Future<void> _confirmFinalizeGuarded() async {
    // Preview the changes before applying.
    final items = await ref.read(stockTakeItemsProvider.future);
    final varied = items
        .where((i) => i.countedQty != null && _differs(i))
        .toList();
    if (!mounted) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(varied.isEmpty
            ? 'Finish with no changes?'
            : 'Correct ${varied.length} product${varied.length == 1 ? '' : 's'}?'),
        content: SizedBox(
          width: 420,
          child: varied.isEmpty
              ? const Text(
                  'Everything you counted matches, so nothing will change.',
                )
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ...varied.take(8).map(_varianceLine),
                      if (varied.length > 8) ...[
                        const SizedBox(height: 6),
                        Text(
                          '…and ${varied.length - 8} more',
                          style: TextStyle(
                            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => popOnce(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => popOnce(ctx, true),
            child: Text(varied.isEmpty ? 'Finish' : 'Correct stock'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    setState(() => _busy = true);
    try {
      final summary =
          await ref.read(stockTakeRepositoryProvider).finalize();
      ref.read(syncEngineProvider).drain();
      if (!mounted) return;
      Navigator.of(context).pop();
      Toaster.of(context).show(_summaryText(summary));
    } catch (e) {
      if (mounted) {
        Toaster.of(context).show('Could not finish the stock take', detail: '$e', problem: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _summaryText(StockTakeSummary s) {
    if (s.applied == 0) {
      return 'Stock take finished\nNothing needed correcting.';
    }
    final parts = <String>['${s.applied} product${s.applied == 1 ? '' : 's'} corrected'];
    if (s.totalDeltaUp > 0) parts.add('+${_fmt(s.totalDeltaUp)} added');
    if (s.totalDeltaDown > 0) parts.add('-${_fmt(s.totalDeltaDown)} missing');
    return parts.join(' · ');
  }

  Widget _varianceLine(StockTakeItemRow item) {
    final delta = (item.countedQty ?? 0) - item.expectedQty;
    final positive = delta > 0;
    final color = positive ? AppTokens.brandSuccess : AppTokens.brandWarning;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(
            positive ? Symbols.arrow_upward_rounded : Symbols.arrow_downward_rounded,
            size: 14,
            color: color,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              item.productName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Text(
            '${_fmt(item.expectedQty)} to ${_fmt(item.countedQty!)}',
            style: const TextStyle(
              fontSize: 12,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${positive ? '+' : ''}${_fmt(delta)}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  static String _fmt(double v) {
    if (v == v.truncateToDouble()) return v.toStringAsFixed(0);
    return v.toStringAsFixed(1);
  }
}

// ─────────────────────────────────────────────────────────────────────────
// Item row
// ─────────────────────────────────────────────────────────────────────────
/// Fractions left over from old arithmetic are not a difference on the shelf.
bool _differs(StockTakeItemRow i) =>
    roundCount(i.countedQty! - i.expectedQty, kg: i.unitOfMeasure == 'kg') != 0;

class _ItemRow extends StatefulWidget {
  const _ItemRow({
    super.key,
    required this.item,
    required this.live,
    required this.onChanged,
    required this.onClear,
  });

  final StockTakeItemRow item;

  /// What the app has right now, which is what an uncounted shelf is compared
  /// with: some may have sold since the count began.
  final double? live;
  final ValueChanged<double> onChanged;
  final VoidCallback onClear;

  @override
  State<_ItemRow> createState() => _ItemRowState();
}

class _ItemRowState extends State<_ItemRow> {
  late final TextEditingController _ctrl;
  late final FocusNode _focus;
  // Track the field's text separately from the DB value so we don't fight
  // the user mid-typing. Sync to DB on blur or commit (Enter).
  String _lastSyncedText = '';

  @override
  void initState() {
    super.initState();
    final initial = widget.item.countedQty == null
        ? ''
        : _fmt(widget.item.countedQty!);
    _ctrl = TextEditingController(text: initial);
    _lastSyncedText = initial;
    _focus = FocusNode();
    _focus.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant _ItemRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // External changes (e.g. clear button) reflect into the field — but only
    // if the user isn't actively editing (to avoid stomping their typing).
    if (!_focus.hasFocus) {
      final fresh = widget.item.countedQty == null
          ? ''
          : _fmt(widget.item.countedQty!);
      if (fresh != _ctrl.text) {
        _ctrl.text = fresh;
        _lastSyncedText = fresh;
      }
    }
  }

  void _onFocusChange() {
    if (!_focus.hasFocus) _commit();
  }

  void _commit() {
    final raw = _ctrl.text.trim();
    if (raw == _lastSyncedText) return;
    if (raw.isEmpty) {
      widget.onClear();
      _lastSyncedText = '';
      return;
    }
    final parsed = double.tryParse(raw.replaceAll(',', '.'));
    if (parsed == null || parsed < 0) {
      // Revert to last synced.
      _ctrl.text = _lastSyncedText;
      return;
    }
    widget.onChanged(parsed);
    _lastSyncedText = raw;
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChange);
    _focus.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  bool get _kg => widget.item.unitOfMeasure == 'kg';

  static String _fmt(double v) {
    if (v == v.truncateToDouble()) return v.toStringAsFixed(0);
    return v.toString();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final item = widget.item;
    final isCounted = item.countedQty != null;
    final expected = roundCount(
      isCounted ? item.expectedQty : widget.live ?? item.expectedQty,
      kg: _kg,
    );
    final delta = isCounted ? roundCount(item.countedQty! - expected, kg: _kg) : 0.0;
    final hasVariance = isCounted && delta != 0;

    return AppRow(
      leading: Icon(
        isCounted ? Symbols.check_circle_rounded : Symbols.radio_button_unchecked_rounded,
        fill: isCounted ? 1 : 0,
        color: isCounted ? scheme.primary : scheme.onSurfaceVariant,
      ),
      title: item.productName,
      subtitle: Text('${item.productSku} · ${_fmt(expected)} expected'),
      onTap: _focus.requestFocus,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isCounted) ...[
            TextButton.icon(
              icon: const Icon(Symbols.check_rounded, size: 18),
              label: const Text('Matches'),
              onPressed: () {
                final text = _fmt(expected < 0 ? 0 : expected);
                _ctrl.text = text;
                _lastSyncedText = text;
                widget.onChanged(double.parse(text));
              },
            ),
            const SizedBox(width: AppTokens.s3),
          ],
          if (hasVariance) ...[
            StatusChip(
              '${delta > 0 ? '+' : ''}${_fmt(delta)}',
              color: delta > 0 ? AppTokens.brandSuccess : AppTokens.brandWarning,
            ),
            const SizedBox(width: AppTokens.s3),
          ],
          SizedBox(
            width: 104,
            child: TextField(
              controller: _ctrl,
              focusNode: _focus,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              // Whole numbers for goods sold one at a time, or half a bottle
              // shows up as a difference nobody can find.
              inputFormatters: [numbersOnly(decimals: _kg ? 2 : 0)],
              // Enter goes to the next product, so a shelf can be counted
              // without reaching for the mouse.
              textInputAction: TextInputAction.next,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: const InputDecoration(hintText: 'Count', isDense: true),
              onSubmitted: (_) => _commit(),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
// Provider
// ─────────────────────────────────────────────────────────────────────────
final stockTakeItemsProvider = StreamProvider<List<StockTakeItemRow>>((ref) {
  return ref.watch(stockTakeRepositoryProvider).watch();
});
