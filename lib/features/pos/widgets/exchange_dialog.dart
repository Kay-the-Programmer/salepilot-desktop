import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../app_providers.dart';
import '../../../data/models/return_record.dart';
import '../../../data/models/sale.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';
import '../../../core/tax/refund.dart';
import '../refund_quote.dart';
import '../../../data/repositories/overrides_repository.dart';
import 'manager_override_dialog.dart';
import '../../../shared/app_ui.dart';
import '../../../core/receipt_escpos.dart';

/// What an exchange leaves the till holding: money to spend on replacements,
/// and the return it came from so the split can be reported back.
class ExchangeResult {
  const ExchangeResult({required this.credit, required this.returnId});

  final double credit;
  final String returnId;
}

/// Exchange: the customer brings goods back and takes something else instead.
///
/// Common at a bar — wrong drink poured, or they change their mind before
/// leaving. It is a return and a sale, not a special kind of transaction, so
/// that is exactly what it records: the goods coming back are refunded (method
/// "Exchange", because no cash leaves the drawer), and the value becomes credit
/// against the replacement items rung up next. The books stay honest — a refund
/// out, a sale in — and the drawer only moves by the difference.
class ExchangeDialog extends ConsumerStatefulWidget {
  const ExchangeDialog({super.key, required this.sale, required this.settings});

  final Sale sale;
  final StoreSettings settings;

  /// The credit earned and the return it came from, or null if the cashier
  /// backed out. The id lets the till report back how much of the refund the
  /// replacement goods ended up covering.
  static Future<ExchangeResult?> show(BuildContext context, Sale sale, StoreSettings settings) {
    return showDialog<ExchangeResult>(
      context: context,
      builder: (_) => ExchangeDialog(sale: sale, settings: settings),
    );
  }

  @override
  ConsumerState<ExchangeDialog> createState() => _ExchangeDialogState();
}

class _ExchangeDialogState extends ConsumerState<ExchangeDialog> {
  final Map<String, double> _qty = {};
  final Map<String, bool> _resellable = {};
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final item in widget.sale.cart) {
      _qty[item.productId] = 0;
      // Most exchanges are sealed stock going straight back on the shelf; a
      // poured drink is not, hence the per-line switch.
      _resellable[item.productId] = true;
    }
  }

  /// What the goods coming back are worth, by the SERVER's rule.
  ///
  /// The same rule as the return dialog, deliberately: a customer must not be
  /// credited one figure for bringing goods back and a different one for
  /// swapping them. An exchange posts a real return, so the server recomputes
  /// this exactly as it does for a refund.
  RefundResult get _refund =>
      refundQuoteFor(widget.sale, _qty, widget.settings);

  /// What the new items can be paid with: the part that was store credit goes
  /// back to store credit instead.
  double get _credit => _refund.handBack;

  bool get _anySelected => _qty.values.any((q) => q > 0);

  Future<void> _submit() async {
    // An exchange hands back real money. A second click must never record a
    // second return against the same sale.
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // An exchange gives back the same money a refund does — it is just spent
      // on replacement goods instead of handed over — so it passes the same
      // gate, and the server refuses it identically.
      final overrideId = await _approvalForRefund();
      if (!mounted) return;
      if (overrideId == _declined) {
        setState(() => _saving = false);
        return;
      }

      final items = <ReturnLineItem>[];
      for (final original in widget.sale.cart) {
        final q = _qty[original.productId] ?? 0;
        if (q <= 0) continue;
        items.add(ReturnLineItem(
          productId: original.productId,
          productName: original.name,
          quantity: q,
          reason: 'Exchange',
          addToStock: _resellable[original.productId] ?? true,
          unitPrice: original.price,
        ));
      }

      final record = await ref.read(returnsRepositoryProvider).createReturn(
            originalSale: widget.sale,
            items: items,
            refund: _refund,
            // Not a cash refund: the money stays in the drawer and is spent on
            // the replacement goods. Recording it as cash would show money
            // leaving that never did.
            refundMethod: 'Exchange',
            overrideId: overrideId,
          );
      ref.read(syncEngineProvider).drain();
      if (!mounted) return;
      // The return is recorded NOW, before the replacements are known, so goods
      // handed back can never be lost if the sale is abandoned. How much of it
      // the replacements end up covering is reported back once the sale is
      // charged — see SalesRepository.reportExchangeCreditApplied.
      Navigator.pop(context, ExchangeResult(credit: _credit, returnId: record.id));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not record the exchange: $e';
      });
    }
  }

  /// Sentinel for "a manager was needed and not got", kept apart from null,
  /// which means none was needed. Cannot collide with a real authorisation:
  /// the server mints those as `OVR-…`.
  static const _declined = 'declined:no-approval';

  Future<String?> _approvalForRefund() async {
    final amount = _refund.amount;
    if (amount <= 0) return null;

    var thresholds = await ref.read(overrideThresholdsProvider.future);
    if (!thresholds.known) {
      ref.invalidate(overrideThresholdsProvider);
      thresholds = await ref.read(overrideThresholdsProvider.future);
    }
    if (!thresholds.requires(OverrideAction.refund, amount)) return null;
    if (!mounted) return _declined;

    final granted = await showManagerOverrideDialog(
      context,
      action: OverrideAction.refund,
      amount: amount,
      amountLabel: formatCurrency(amount, widget.settings),
      message:
          'This store asks a manager about a refund this large. An exchange '
          'gives back the same money — it is spent on the replacement goods '
          'rather than handed over.',
    );
    return granted?.id ?? _declined;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final receipt = receiptCode(widget.sale.transactionId);

    return AlertDialog(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Exchange'),
          Text(
            'Receipt $receipt',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
      content: SizedBox(
        width: 620,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Choose what the customer is bringing back. You will then ring up '
              'the replacement items, and this value pays for them.',
              style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.separated(
                itemCount: widget.sale.cart.length,
                separatorBuilder: (_, _) => const SizedBox.shrink(),
                itemBuilder: (context, i) {
                  final item = widget.sale.cart[i];
                  final q = _qty[item.productId] ?? 0;
                  // What is left to bring back, not what was sold: goods
                  // already returned cannot be swapped as well.
                  final most = item.returnableQuantity;
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                              Text(
                                '${formatCurrency(item.price, widget.settings)} each · '
                                '${most <= 0 ? 'already returned' : '${most.toStringAsFixed(most % 1 == 0 ? 0 : 2)} sold'}',
                                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                              ),
                              if (q > 0)
                                Row(
                                  children: [
                                    Checkbox(
                                      visualDensity: VisualDensity.compact,
                                      value: _resellable[item.productId] ?? true,
                                      onChanged: (v) =>
                                          setState(() => _resellable[item.productId] = v ?? true),
                                    ),
                                    Text(
                                      'Put back in stock',
                                      style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'One less',
                          icon: const Icon(Symbols.remove_rounded),
                          onPressed: q <= 0
                              ? null
                              : () => setState(() => _qty[item.productId] = (q - 1).clamp(0, most).toDouble()),
                        ),
                        SizedBox(
                          width: 44,
                          child: Text(
                            q.toStringAsFixed(q % 1 == 0 ? 0 : 2),
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                          ),
                        ),
                        IconButton(
                          tooltip: 'One more',
                          icon: const Icon(Symbols.add_rounded),
                          onPressed: q >= most
                              ? null
                              : () => setState(() => _qty[item.productId] = (q + 1).clamp(0, most).toDouble()),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Towards the new items', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                Text(
                  formatCurrency(_credit, widget.settings),
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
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
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: (!_anySelected || _saving) ? null : _submit,
          child: _saving ? const BusyDot() : const Text('Take these back'),
        ),
      ],
    );
  }
}
