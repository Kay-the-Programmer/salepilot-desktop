import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app_providers.dart';
import '../../../data/models/sale.dart';
import '../../../data/models/store_settings.dart';
import '../../../data/repositories/sales_repository.dart';
import '../../../shared/currency.dart';

/// Take money against an invoice without leaving the till.
///
/// A customer who bought on account walks in to settle up; making the cashier
/// open the web app to accept their cash is how a payment ends up never being
/// recorded. Lists the store's OPEN RECEIVABLES from the server — this settles
/// receivables, so it has to show the receivables ledger and not just the sales
/// this machine happens to have cached. If the server is unreachable it falls
/// back to the cache and says so, and the payment queues like a sale does.
class RecordPaymentDialog extends ConsumerStatefulWidget {
  const RecordPaymentDialog({super.key, required this.settings});

  final StoreSettings settings;

  static Future<bool?> show(BuildContext context, StoreSettings settings) {
    return showDialog<bool>(
      context: context,
      builder: (_) => RecordPaymentDialog(settings: settings),
    );
  }

  @override
  ConsumerState<RecordPaymentDialog> createState() => _RecordPaymentDialogState();
}

class _RecordPaymentDialogState extends ConsumerState<RecordPaymentDialog> {
  final _search = TextEditingController();
  final _amount = TextEditingController();
  Future<ReceivablesResult>? _future;
  Sale? _selected;
  String _method = 'Cash';
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _future = ref.read(salesRepositoryProvider).openReceivables();
    final methods = widget.settings.effectiveMethods;
    if (methods.isNotEmpty) _method = methods.first.name;
  }

  @override
  void dispose() {
    _search.dispose();
    _amount.dispose();
    super.dispose();
  }

  double _owing(Sale s) => (s.total - s.amountPaid).clamp(0, double.infinity).toDouble();

  void _select(Sale sale) {
    setState(() {
      _selected = sale;
      _error = null;
      // Settling in full is the common case, so it is pre-filled — a part
      // payment just means typing over it.
      _amount.text = _owing(sale).toStringAsFixed(2);
    });
  }

  Future<void> _submit() async {
    // This banks a customer payment. Twice would credit the invoice twice.
    if (_saving) return;
    final sale = _selected;
    if (sale == null) return;
    final amount = double.tryParse(_amount.text.trim()) ?? 0;
    if (amount <= 0) {
      setState(() => _error = 'Enter how much the customer is paying.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(salesRepositoryProvider).recordPayment(
            sale: sale,
            amount: amount,
            method: _method,
          );
      ref.read(syncEngineProvider).drain();
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      setState(() {
        _saving = false;
        _error = e is ArgumentError ? '${e.message}' : 'Could not record the payment: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final methods = widget.settings.effectiveMethods;

    return AlertDialog(
      title: const Text('Record a payment'),
      content: SizedBox(
        width: 620,
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _search,
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search by customer or receipt number',
                isDense: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: FutureBuilder<ReceivablesResult>(
                future: _future,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final term = _search.text.trim().toLowerCase();
                  final result = snap.data;
                  final all = result?.sales ?? const <Sale>[];
                  final rows = term.isEmpty
                      ? all
                      : all
                          .where((s) =>
                              (s.customerName ?? '').toLowerCase().contains(term) ||
                              s.transactionId.toLowerCase().contains(term))
                          .toList();

                  if (rows.isEmpty) {
                    return Center(
                      child: Text(
                        all.isEmpty
                            ? (result?.fromServer ?? false)
                                ? 'Nothing is owing — every invoice is settled.'
                                : 'Offline, and nothing on this till is owing. Reconnect to see the full receivables list.'
                            : 'No open invoice matches “${_search.text.trim()}”.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    );
                  }

                  final outstanding = all.fold<double>(0, (sum, s) => sum + _owing(s));

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // What the whole ledger is owed, so the cashier can see
                      // this is the store's receivables and not just this till's.
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${all.length} open invoice${all.length == 1 ? '' : 's'}'
                                ' · ${formatCurrency(outstanding, widget.settings)} outstanding',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            if (!(result?.fromServer ?? true))
                              Tooltip(
                                message: 'Could not reach the server — showing invoices cached '
                                    'on this till. Others may be missing.',
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.cloud_off, size: 14, color: scheme.error),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Offline list',
                                      style: TextStyle(fontSize: 12, color: scheme.error),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView.separated(
                          itemCount: rows.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, i) {
                            final s = rows[i];
                            final selected = _selected?.transactionId == s.transactionId;
                            final receipt = s.transactionId.length > 8
                                ? s.transactionId.substring(0, 8).toUpperCase()
                                : s.transactionId;
                            final age = _daysOld(s.timestamp);
                            return ListTile(
                              selected: selected,
                              selectedTileColor: scheme.primary.withValues(alpha: 0.08),
                              title: Text(
                                s.customerName ?? 'Walk-in',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              subtitle: Text(
                                '#$receipt · ${_when(s.timestamp)}'
                                '${age != null ? ' · $age' : ''}'
                                '${s.amountPaid > 0 ? ' · part-paid ${formatCurrency(s.amountPaid, widget.settings)}' : ''}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              trailing: Text(
                                formatCurrency(_owing(s), widget.settings),
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  color: selected ? scheme.primary : scheme.onSurface,
                                ),
                              ),
                              onTap: () => _select(s),
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            if (_selected != null) ...[
              const Divider(height: 20),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _amount,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                      decoration: InputDecoration(
                        labelText: 'Amount paid',
                        prefixText: widget.settings.currencySymbol,
                        isDense: true,
                        helperText: 'Owing ${formatCurrency(_owing(_selected!), widget.settings)}',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: methods.any((m) => m.name == _method) ? _method : null,
                      decoration: const InputDecoration(labelText: 'Paid by', isDense: true),
                      items: [
                        for (final m in methods)
                          DropdownMenuItem(value: m.name, child: Text(m.name)),
                      ],
                      onChanged: (v) => setState(() => _method = v ?? _method),
                    ),
                  ),
                ],
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: scheme.error, fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton(
          onPressed: (_selected == null || _saving) ? null : _submit,
          child: Text(_saving ? 'Recording…' : 'Take payment'),
        ),
      ],
    );
  }

  String _when(String iso) {
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return '';
    return '${d.day}/${d.month}/${d.year}';
  }

  /// How long the debt has been outstanding — the thing that matters most on a
  /// receivables list, and the reason it is ordered oldest-first.
  String? _daysOld(String iso) {
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return null;
    final days = DateTime.now().difference(d).inDays;
    if (days < 1) return 'today';
    if (days == 1) return '1 day old';
    return '$days days old';
  }
}
