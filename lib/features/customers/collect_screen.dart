import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme.dart';
import '../../core/url_launcher.dart';
import '../../data/models/owing.dart';
import '../../data/models/store_settings.dart';
import '../../data/repositories/collect_repository.dart';
import '../../shared/currency.dart';
import 'receive_payment_dialog.dart';
import '../../shared/app_ui.dart';

/// Collect: who owes the shop, whoever should have paid first on top, and
/// taking their money without leaving the till. The web till's Collect view
/// and the phone's, row for row.
class CollectScreen extends ConsumerStatefulWidget {
  const CollectScreen({super.key, required this.settings, this.customerId});

  final StoreSettings settings;

  /// Opens straight onto this customer's payment.
  final String? customerId;

  static Future<void> show(BuildContext context, StoreSettings settings, {String? customerId}) =>
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CollectScreen(settings: settings, customerId: customerId),
      ));

  @override
  ConsumerState<CollectScreen> createState() => _CollectScreenState();
}

class _CollectScreenState extends ConsumerState<CollectScreen> {
  final _search = TextEditingController();
  Owing? _data;
  String? _error;
  bool _loading = false;
  bool _openedFor = false;

  String _money(double v) => formatCurrency(v, widget.settings);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final next = await ref.read(collectRepositoryProvider).owing();
      if (!mounted) return;
      setState(() {
        _data = next;
        _error = null;
      });
      if (!_openedFor && widget.customerId != null) {
        _openedFor = true;
        final match = next.customers.where((c) => c.customerId == widget.customerId).firstOrNull;
        if (match != null) _collect(match);
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not load who owes.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _collect(OwingCustomer c) async {
    final paid = await ReceivePaymentDialog.show(context, c, widget.settings);
    if (paid) _load();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final data = _data;
    final totals = data == null ? null : owingTotals(data);
    final shown = data == null ? const <OwingCustomer>[] : searchOwing(data.customers, _search.text);
    final f = DateFormat.yMMMd();

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(totals == null ? 'Collect' : '${_money(totals.owed)} to collect'),
          if (data != null && data.customers.isNotEmpty)
            Text.rich(
              TextSpan(
                text: '${data.customers.length} ${data.customers.length == 1 ? 'customer' : 'customers'}',
                children: [
                  if (totals!.late > 0)
                    TextSpan(
                      text: ' · ${_money(totals.overdue)} overdue',
                      style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600),
                    ),
                ],
              ),
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, color: scheme.onSurfaceVariant),
            ),
        ]),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            icon: _loading ? const BusyDot(size: 18) : const Icon(Symbols.refresh_rounded),
            tooltip: 'Refresh',
          ),
          const SizedBox(width: AppTokens.s2),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_error != null && data != null)
              Padding(
                padding: const EdgeInsets.all(AppTokens.s4),
                child: Row(children: [
                  Icon(Symbols.cloud_off_rounded, color: scheme.error),
                  const SizedBox(width: 8),
                  Expanded(child: Text('$_error Showing the last list loaded.')),
                ]),
              ),
            if (data != null && data.customers.isEmpty)
              Expanded(
                child: EmptyState(
                  icon: Symbols.check_circle_rounded,
                  title: 'Nobody owes you anything',
                  message: 'When you sell with “Pay later”, the customer shows here until they have paid.',
                  action: FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Back to the till'),
                  ),
                ),
              )
            else ...[
              if (data != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppTokens.s4, AppTokens.s4, AppTokens.s4, AppTokens.s2),
                  child: AppSearchField(
                    controller: _search,
                    autofocus: true,
                    hint: 'Name, phone or receipt number',
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              if (data != null && data.customers.isNotEmpty && shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(AppTokens.s4),
                  child: Text('Nobody who owes matches “${_search.text.trim()}”.'),
                ),
              Expanded(
                child: data == null
                    // Failed with nothing saved to show: say so and offer
                    // another go, instead of a spinner that never stops.
                    ? _loading
                        ? const Center(child: CircularProgressIndicator())
                        : EmptyState(
                            icon: Symbols.cloud_off_rounded,
                            title: 'Could not load who owes you',
                            message: 'This list needs the internet. Check the connection and try again.',
                            action: FilledButton(onPressed: _load, child: const Text('Try again')),
                          )
                    : ListView.separated(
                        padding: const EdgeInsets.all(AppTokens.s4),
                        itemCount: shown.length,
                        separatorBuilder: (_, _) => const SizedBox.shrink(),
                        itemBuilder: (context, i) {
                          final c = shown[i];
                          final due = dueLabel(c.dueOn, data.today);
                          final dueDate = DateTime.tryParse(c.dueOn);
                          return AppRow(
                            leading: InitialAvatar(c.name),
                            title: c.name,
                            subtitle: Text.rich(TextSpan(children: [
                              TextSpan(
                                text: due.text,
                                style: due.late ? TextStyle(color: scheme.error, fontWeight: FontWeight.w600) : null,
                              ),
                              TextSpan(
                                text: '${dueDate == null ? '' : ' · ${f.format(dueDate)}'}'
                                    '${c.invoices.length > 1 ? ' · ${c.invoices.length} sales' : ''}',
                              ),
                            ])),
                            value: _money(c.owed),
                            onTap: () => _collect(c),
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              if (c.phone.isNotEmpty)
                                IconButton(
                                  tooltip: 'Call ${c.name}',
                                  icon: const Icon(Symbols.call_rounded),
                                  onPressed: () => openExternalUrl('tel:${c.phone}'),
                                ),
                              FilledButton.tonal(onPressed: () => _collect(c), child: const Text('Collect')),
                            ]),
                          );
                        },
                      ),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}
