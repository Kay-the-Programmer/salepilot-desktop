import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/api/api_client.dart';
import '../../../data/models/customer_order.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';
import '../../../shared/tap_guard.dart';

/// Orders customers sent in from their own phones, waiting for the till.
///
/// ONLINE ONLY, deliberately, like the bills: an order belongs to the floor,
/// not to this machine. Oldest first, because the table that has been waiting
/// longest is the one to serve — not the one that happens to be last in.
///
/// Accepting is handed back to the till screen rather than done here: what
/// "accept" means depends on how this venue works (onto the table's bill, or
/// straight into the cart to ring up now), and that belongs in one place.
class TableOrdersDialog extends ConsumerStatefulWidget {
  const TableOrdersDialog({
    super.key,
    required this.settings,
    required this.onAccept,
    required this.acceptLabel,
  });

  final StoreSettings settings;

  /// Take the order. Returns true when it was taken, false when it was not —
  /// the till screen has already told the user why.
  final Future<bool> Function(CustomerOrder order) onAccept;

  /// What accepting does here, in the venue's own terms: "Accept onto the
  /// bill" or "Accept and ring up".
  final String acceptLabel;

  @override
  ConsumerState<TableOrdersDialog> createState() => _TableOrdersDialogState();
}

class _TableOrdersDialogState extends ConsumerState<TableOrdersDialog> with TapGuard {
  List<CustomerOrder>? _orders;
  String? _error;
  bool _loading = true;
  String? _busyId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final orders = await ref.read(qrOrdersRepositoryProvider).listOrders();
      if (!mounted) return;
      setState(() {
        _orders = orders;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No connection — table orders are shared between tills, so they need one.';
        _loading = false;
      });
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _accept(CustomerOrder order) async {
    if (_busyId != null) return;
    setState(() => _busyId = order.id);
    try {
      final taken = await widget.onAccept(order);
      if (taken && mounted) await _load();
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _decline(CustomerOrder order) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _DeclineDialog(tableLabel: order.tableLabel),
    );
    if (reason == null || reason.trim().isEmpty || !mounted) return;
    setState(() => _busyId = order.id);
    try {
      await ref.read(qrOrdersRepositoryProvider).reject(order.id, reason.trim());
      _say('${order.tableLabel} was told: $reason');
      await _load();
    } on ApiException catch (e) {
      _say(e.message);
    } catch (_) {
      _say('No connection — the order was not declined.');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  /// An order somebody took and then walked away from, with no bill behind it.
  /// Back in the queue it goes, so another till can serve the table.
  Future<void> _handBack(CustomerOrder order) async {
    setState(() => _busyId = order.id);
    try {
      await ref.read(qrOrdersRepositoryProvider).release(order.id);
      _say('${order.tableLabel} is back in the queue.');
      await _load();
    } on ApiException catch (e) {
      _say(e.message);
    } catch (_) {
      _say('No connection — the order was not handed back.');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final orders = _orders ?? const <CustomerOrder>[];
    final waiting = orders.where((o) => o.isPending).length;

    return AlertDialog(
      title: Row(
        children: [
          Expanded(
            child: Text(_loading || _error != null
                ? 'Table orders'
                : waiting == 0
                    ? 'Table orders'
                    : '$waiting order${waiting == 1 ? '' : 's'} waiting'),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        height: 520,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? _offline(context)
                : orders.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(AppTokens.s6),
                          child: Text(
                            'Nothing waiting. Orders customers send in by scanning the '
                            'code on their table turn up here.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      )
                    : ListView.separated(
                        itemCount: orders.length,
                        separatorBuilder: (_, _) => const SizedBox(height: AppTokens.s2),
                        itemBuilder: (_, i) => _card(context, orders[i]),
                      ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }

  Widget _offline(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.s6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off, size: 40, color: scheme.onSurfaceVariant),
            const SizedBox(height: AppTokens.s3),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: AppTokens.s2),
            Text(
              'You can still ring up and take payment for a sale right now.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: AppTokens.s4),
            OutlinedButton(onPressed: _load, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, CustomerOrder order) {
    final scheme = Theme.of(context).colorScheme;
    final busy = _busyId == order.id;
    final taken = order.isAccepted;

    return Container(
      decoration: BoxDecoration(
        color: taken ? scheme.surfaceContainerHighest : scheme.surfaceContainerLowest,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
      ),
      padding: const EdgeInsets.all(AppTokens.s3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      order.tableLabel,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      [
                        if ((order.customerName ?? '').isNotEmpty) order.customerName!,
                        if ((order.customerPhone ?? '').isNotEmpty) order.customerPhone!,
                        _age(order.placedAt),
                        if (taken) 'taken${order.isOnBill ? ' · on the bill' : ''}',
                      ].where((s) => s.isNotEmpty).join(' · '),
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Text(
                formatCurrency(order.estimatedTotal, widget.settings),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: AppTokens.s2),
          for (final line in order.items)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(
                children: [
                  SizedBox(
                    width: 34,
                    child: Text(
                      '${_qty(line.quantity)}×',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      line.note == null || line.note!.isEmpty
                          ? line.name
                          : '${line.name} — ${line.note}',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  Text(
                    formatCurrency(line.lineTotal, widget.settings),
                    style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          if ((order.note ?? '').isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '“${order.note}”',
              style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: scheme.onSurfaceVariant),
            ),
          ],
          if ((order.offerLabel ?? '').isNotEmpty) ...[
            const SizedBox(height: AppTokens.s2),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: scheme.secondary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              ),
              child: Text(
                '${order.offerLabel} — ${formatCurrency(order.offerDiscount, widget.settings)} off',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: scheme.secondary,
                ),
              ),
            ),
          ],
          const SizedBox(height: AppTokens.s2),
          Row(
            children: [
              if (busy)
                const Padding(
                  padding: EdgeInsets.only(right: AppTokens.s2),
                  child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                ),
              const Spacer(),
              if (order.isPending) ...[
                TextButton(
                  onPressed: busy ? null : () => guard(() => _decline(order), tag: order.id),
                  child: const Text('Decline'),
                ),
                const SizedBox(width: AppTokens.s2),
                // Guarded by the order id: two clicks on one card are one
                // accept, while two waiters taking two different tables at the
                // same moment are untouched.
                FilledButton(
                  onPressed: busy ? null : () => guard(() => _accept(order), tag: order.id),
                  child: Text(widget.acceptLabel),
                ),
              ] else if (taken && !order.isOnBill)
                OutlinedButton(
                  onPressed: busy ? null : () => guard(() => _handBack(order), tag: order.id),
                  child: const Text('Hand back'),
                )
              else
                Text(
                  'On ${order.tableLabel}’s bill',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static String _qty(double q) =>
      q == q.roundToDouble() ? q.toStringAsFixed(0) : q.toStringAsFixed(2);

  /// "4 min" rather than a timestamp: on a floor, how long they have waited is
  /// the only thing anyone reads.
  static String _age(String? iso) {
    if (iso == null) return '';
    final placed = DateTime.tryParse(iso);
    if (placed == null) return '';
    final mins = DateTime.now().difference(placed.toLocal()).inMinutes;
    if (mins < 1) return 'just now';
    if (mins < 60) return '$mins min';
    final hours = mins ~/ 60;
    return hours == 1 ? '1h' : '${hours}h';
  }
}

/// Why the order is not coming. The customer reads this on their phone, so it
/// is required rather than optional — "declined" with no reason leaves a table
/// waiting for food that was never going to arrive.
class _DeclineDialog extends StatefulWidget {
  const _DeclineDialog({required this.tableLabel});

  final String tableLabel;

  @override
  State<_DeclineDialog> createState() => _DeclineDialogState();
}

class _DeclineDialogState extends State<_DeclineDialog> {
  final _ctrl = TextEditingController();

  static const _quick = [
    'Kitchen is closed',
    'We’ve run out',
    'Too busy right now',
  ];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final v = _ctrl.text.trim();
    if (v.isEmpty) return;
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Decline ${widget.tableLabel}'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The customer sees this on their phone, so say what happened.',
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppTokens.s3),
            Wrap(
              spacing: AppTokens.s2,
              runSpacing: AppTokens.s2,
              children: [
                for (final q in _quick)
                  ActionChip(
                    label: Text(q),
                    onPressed: () => Navigator.pop(context, q),
                  ),
              ],
            ),
            const SizedBox(height: AppTokens.s3),
            TextField(
              controller: _ctrl,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                labelText: 'Or write your own',
                hintText: 'The chef has gone home',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Decline')),
      ],
    );
  }
}
