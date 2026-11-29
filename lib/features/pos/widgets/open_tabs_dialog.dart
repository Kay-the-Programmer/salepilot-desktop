import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/api/api_client.dart';
import '../../../data/models/open_tab.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';

/// The open bills on the floor.
///
/// ONLINE ONLY, deliberately, and it says so rather than showing an empty
/// floor: a bill is shared between the tills, so a cached list would let two
/// devices disagree about what a table owes. Ordinary offline selling is
/// unaffected, and the message says that too — a cashier who cannot see the
/// bills must still know they can take a sale.
///
/// A list, not a floor plan: a floor plan has to be drawn and maintained before
/// anyone can take an order, and a venue that has just installed a till wants
/// to serve the room tonight.
class OpenTabsDialog extends ConsumerStatefulWidget {
  const OpenTabsDialog({super.key, required this.settings});

  final StoreSettings settings;

  @override
  ConsumerState<OpenTabsDialog> createState() => _OpenTabsDialogState();
}

class _OpenTabsDialogState extends ConsumerState<OpenTabsDialog> {
  List<OpenTab>? _tabs;
  String? _error;
  bool _loading = true;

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
      final tabs = await ref.read(tabsRepositoryProvider).list();
      if (!mounted) return;
      setState(() {
        _tabs = tabs;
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
        _error = 'No connection — bills are shared between tills, so they need one.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final noun = widget.settings.billNoun.toLowerCase();
    final scheme = Theme.of(context).colorScheme;
    final tabs = _tabs ?? const <OpenTab>[];
    final total = tabs.fold<double>(0, (s, t) => s + t.subtotal);

    return AlertDialog(
      title: Row(
        children: [
          Expanded(
            child: Text(_loading || _error != null
                ? 'Open ${noun}s'
                : '${tabs.length} open ${tabs.length == 1 ? noun : '${noun}s'}'),
          ),
          if (!_loading && _error == null && tabs.isNotEmpty)
            Text(
              formatCurrency(total, widget.settings),
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        height: 460,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? _offline(context)
                : tabs.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(AppTokens.s6),
                          child: Text(
                            'No open ${noun}s. Ring up an order, then save it to a $noun to '
                            'keep it open and add to it later.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      )
                    : ListView.separated(
                        itemCount: tabs.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, i) => _row(context, tabs[i]),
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

  Widget _row(BuildContext context, OpenTab tab) {
    final scheme = Theme.of(context).colorScheme;
    final busy = tab.isSettling;
    return Opacity(
      opacity: busy ? 0.6 : 1,
      child: ListTile(
        // A bill another till is paying stays listed and is simply not
        // openable: it is still on the floor, and a waiter needs to see where
        // it went rather than watch it vanish.
        enabled: !busy,
        onTap: busy ? null : () => Navigator.pop(context, tab),
        title: Text(tab.label, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text([
          '${_qty(tab.itemCount)} item${tab.itemCount == 1 ? '' : 's'}',
          _age(tab.openedAt),
          if (tab.openedByName != null && tab.openedByName!.isNotEmpty) tab.openedByName!,
          if (busy) 'being paid at another till',
        ].join(' · ')),
        trailing: Text(
          formatCurrency(tab.subtotal, widget.settings),
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 15,
            color: scheme.onSurface,
          ),
        ),
      ),
    );
  }

  static String _qty(double q) =>
      q == q.roundToDouble() ? q.toStringAsFixed(0) : q.toStringAsFixed(2);

  /// "17 min" rather than a timestamp — on a floor, age is what matters.
  static String _age(String iso) {
    final opened = DateTime.tryParse(iso);
    if (opened == null) return '';
    final mins = DateTime.now().difference(opened.toLocal()).inMinutes;
    if (mins < 1) return 'just now';
    if (mins < 60) return '$mins min';
    final hours = mins ~/ 60;
    final rest = mins % 60;
    return rest == 0 ? '${hours}h' : '${hours}h ${rest}m';
  }
}

/// Asks what to call a new bill. One field, and Enter saves: a table number
/// typed in a hurry, nothing a waiter has to read.
class BillLabelDialog extends StatefulWidget {
  const BillLabelDialog({super.key, required this.noun});

  final String noun;

  @override
  State<BillLabelDialog> createState() => _BillLabelDialogState();
}

class _BillLabelDialogState extends State<BillLabelDialog> {
  final _ctrl = TextEditingController();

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
      title: Text('New ${widget.noun.toLowerCase()}'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Give it a name so anyone can find it — a table number, or the '
              'customer’s name.',
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppTokens.s3),
            TextField(
              controller: _ctrl,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: '${widget.noun} name',
                hintText: '${widget.noun} 4',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Save the order')),
      ],
    );
  }
}
