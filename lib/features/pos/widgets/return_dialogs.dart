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
import '../../../core/theme.dart';
import '../../../core/receipt_escpos.dart';

/// Short receipt reference — the head of the transaction id, which is what a
/// printed receipt shows.
String _receiptRef(Sale sale) => receiptCode(sale.transactionId);

/// What the sale WAS, in one scannable line: "2× Sourdough +3 more".
///
/// A cashier facing a customer holding a loaf of bread cannot match a
/// transaction id to anything; the goods are what they can see. Used as the
/// title on both return steps so the same sale reads the same way throughout.
///
/// When a search term is active the MATCHING line leads, so typing a product
/// name shows that product on every hit rather than whatever happened to be
/// first in each basket. Falls back to the receipt number only when the cart is
/// genuinely unknown.
String saleGoodsTitle(Sale sale, [String term = '']) {
  final cart = sale.cart;
  if (cart.isEmpty) return 'Receipt ${_receiptRef(sale)}';
  final t = term.trim().toLowerCase();
  final idx = t.isEmpty ? -1 : cart.indexWhere((i) => i.name.toLowerCase().contains(t));
  final lead = cart[idx >= 0 ? idx : 0];
  // Quantities are doubles (weighed goods sell as 1.5kg), so a whole number
  // must not render as "2.0×".
  final qty = lead.quantity;
  final qtyLabel = qty == qty.roundToDouble() ? qty.toStringAsFixed(0) : qty.toString();
  final label = '${qty > 1 ? '$qtyLabel× ' : ''}${lead.name.isEmpty ? 'Item' : lead.name}';
  return cart.length > 1 ? '$label +${cart.length - 1} more' : label;
}

/// Off what the customer owes: goods back on a sale they have not paid for.
const kRefundOnAccount = 'on_account';
const kRefundStoreCredit = 'store_credit';

String refundMethodLabel(String method) => switch (method) {
      kRefundOnAccount => 'Off what they owe',
      kRefundStoreCredit => 'Store credit',
      _ => method,
    };

/// How a refund on [sale] can be given back, the likeliest first.
///
/// The server refuses money on a sale nobody has paid for, and refuses credit
/// with no customer to hold it, so neither is offered.
List<String> refundMethodsFor(Sale sale, StoreSettings settings) {
  final hasCustomer = (sale.customerId ?? '').isNotEmpty;
  final owes = sale.balanceDue > 0;
  final tenders = [for (final m in settings.effectiveMethods) m.name];
  final cash = tenders.where(settings.isCashMethod).firstOrNull;
  return [
    if (hasCustomer && owes && sale.amountPaid <= 0.005) kRefundOnAccount,
    ?cash,
    for (final t in tenders)
      if (t != cash) t,
    if (hasCustomer && owes && sale.amountPaid > 0.005) kRefundOnAccount,
    if (hasCustomer && settings.enableStoreCredit) kRefundStoreCredit,
  ];
}

/// Day the sale was rung, for the return header.
String _formatSaleDate(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  return '${d.day}/${d.month}/${d.year}';
}

/// Step 1: pick a sale from the recent cache.
class FindSaleDialog extends ConsumerStatefulWidget {
  const FindSaleDialog({super.key, required this.settings});
  final StoreSettings settings;

  static Future<Sale?> show(BuildContext context, StoreSettings settings) {
    return showDialog<Sale>(
      context: context,
      builder: (_) => FindSaleDialog(settings: settings),
    );
  }

  @override
  ConsumerState<FindSaleDialog> createState() => _FindSaleDialogState();
}

class _FindSaleDialogState extends ConsumerState<FindSaleDialog> {
  final _searchCtrl = TextEditingController();
  String _q = '';
  Future<List<Sale>>? _future;

  @override
  void initState() {
    super.initState();
    _future = ref.read(returnsRepositoryProvider).recentSales(limit: 100);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Which sale is coming back?'),
      content: SizedBox(
        width: 560,
        height: 460,
        child: Column(
          children: [
            AppSearchField(
              controller: _searchCtrl,
              autofocus: true,
              hint: 'Item, customer or receipt number, or scan the receipt',
              onChanged: (v) => setState(() => _q = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: FutureBuilder<List<Sale>>(
                future: _future,
                builder: (context, snap) {
                  if (!snap.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final all = snap.data!;
                  final q = _q.trim().toLowerCase();
                  final filtered = q.isEmpty
                      ? all
                      : all.where((s) =>
                          s.transactionId.toLowerCase().contains(q) ||
                          (s.customerName ?? '').toLowerCase().contains(q) ||
                          // The list is titled by what was sold, so it has to be
                          // searchable that way too — a customer returning bread
                          // rarely brings the receipt number with them.
                          s.cart.any((i) => i.name.toLowerCase().contains(q))).toList();
                  if (filtered.isEmpty) {
                    return EmptyState(
                      icon: Symbols.receipt_long_rounded,
                      title: q.isEmpty ? 'No sales on this till yet' : 'No sale matches',
                      message: 'Only recent sales are kept on this till.',
                    );
                  }
                  return ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox.shrink(),
                    itemBuilder: (_, i) {
                      final s = filtered[i];
                      final receipt = _receiptRef(s);
                      return AppRow(
                        // WHAT WAS SOLD leads the row. A receipt number
                        // identifies nothing to a cashier facing a customer
                        // holding the goods; the product name does. The number
                        // is still here, one line down, for when they do have
                        // the receipt.
                        title: saleGoodsTitle(s, q),
                        subtitle: Text(
                          [
                            _formatTime(s.timestamp),
                            if (s.customerName != null) s.customerName!,
                            receipt,
                          ].join(' · '),
                        ),
                        value: formatCurrency(s.total, widget.settings),
                        trailing: const Icon(Symbols.chevron_right_rounded),
                        onTap: () => Navigator.pop(context, s),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      ],
    );
  }

  String _formatTime(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
          '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return iso;
    }
  }
}

/// Step 2: choose which items + quantities to refund.
class ReturnFormDialog extends ConsumerStatefulWidget {
  const ReturnFormDialog({super.key, required this.sale, required this.settings});
  final Sale sale;
  final StoreSettings settings;

  static Future<ReturnRecord?> show(BuildContext context, Sale sale, StoreSettings settings) {
    return showDialog<ReturnRecord>(
      context: context,
      builder: (_) => ReturnFormDialog(sale: sale, settings: settings),
    );
  }

  @override
  ConsumerState<ReturnFormDialog> createState() => _ReturnFormDialogState();
}

class _ReturnFormDialogState extends ConsumerState<ReturnFormDialog> {
  late final Map<String, _RowState> _rows;
  /// The web till's list, so returns can be compared by reason across tills.
  static const _reasons = ['Defective / Damaged', 'Wrong Item', 'Changed Mind', 'Other'];
  String _reason = _reasons.first;
  late final List<String> _refundMethods = refundMethodsFor(widget.sale, widget.settings);
  late String _refundMethod = _refundMethods.first;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _rows = {
      for (final item in widget.sale.cart)
        // What is LEFT, not what was sold: goods already given back on an
        // earlier return are not there to be returned a second time, and the
        // server refuses the excess anyway.
        item.productId: _RowState(
          maxQty: item.returnableQuantity,
          qty: 0,
          addToStock: true,
        ),
    };
  }

  /// What to give back, worked out the way the SERVER works it out.
  ///
  /// The server ignores the figure the till sends and recomputes the refund
  /// from the sale as it was charged, tax class by tax class. This runs the
  /// same rule, so the figure the cashier reads out to the customer is the
  /// figure that is actually paid. The old proportional sum — the sale's tax
  /// scaled by value returned — over-refunded zero-rated and exempt goods, and
  /// drifted further once the till began storing an ex-tax subtotal.
  RefundResult get _refund => refundQuoteFor(
        widget.sale,
        {for (final entry in _rows.entries) entry.key: entry.value.qty},
        widget.settings,
      );

  double get _subtotal => _refund.net;
  double get _taxRefund => _refund.tax;
  double get _totalRefund => _refund.amount;

  bool get _anySelected => _rows.values.any((r) => r.qty > 0);

  Future<void> _submit() async {
    // A refund hands back real money. A second click must never record a
    // second return against the same sale.
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // A large refund is where a till leaks money, so past the store's limit
      // it takes a manager. Asked HERE, before anything is recorded: the
      // server refuses an unapproved refund with a 403, and a till is
      // offline-first, so by the time a queued return is pushed the customer
      // has their money and has gone.
      final overrideId = await _approvalForRefund();
      if (!mounted) return;
      if (overrideId == _declined) {
        setState(() => _saving = false);
        return;
      }

      final items = <ReturnLineItem>[];
      for (final original in widget.sale.cart) {
        final row = _rows[original.productId]!;
        if (row.qty <= 0) continue;
        items.add(ReturnLineItem(
          productId: original.productId,
          productName: original.name,
          quantity: row.qty,
          reason: _reason,
          addToStock: row.addToStock,
          unitPrice: original.price,
        ));
      }
      final record = await ref.read(returnsRepositoryProvider).createReturn(
            originalSale: widget.sale,
            items: items,
            refund: _refund,
            refundMethod: _refundMethod,
            overrideId: overrideId,
          );
      // Trigger an immediate sync attempt — fire and forget.
      ref.read(syncEngineProvider).drain();
      if (!mounted) return;
      Navigator.pop(context, record);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  /// Sentinel for "a manager was needed and not got". Distinct from null,
  /// which means no approval was needed at all. Cannot collide with a real
  /// authorisation: the server mints those as `OVR-…`.
  static const _declined = 'declined:no-approval';

  /// The approval to put on the return, null when none is needed, or
  /// [_declined] when one was needed and the cashier backed out.
  Future<String?> _approvalForRefund() async {
    final amount = _totalRefund;
    if (amount <= 0) return null;

    var thresholds = await ref.read(overrideThresholdsProvider.future);
    if (!thresholds.known) {
      // Never fetched — the till opened with no connection. Ask again rather
      // than go the whole shift without preflighting. Still only a courtesy:
      // the server remains the one that refuses.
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
    );
    return granted?.id ?? _declined;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final receipt = _receiptRef(widget.sale);

    return AlertDialog(
      // Titled by the GOODS, not the transaction id — the cashier is looking at
      // the items in front of them, and "Return — Receipt #A1B2C3D4" told them
      // nothing about whether they had opened the right sale. The receipt
      // number stays underneath for when the customer does have the slip.
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Return ${saleGoodsTitle(widget.sale)}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            'Receipt $receipt · ${_formatSaleDate(widget.sale.timestamp)} · '
            '${formatCurrency(widget.sale.chargedTotal, widget.settings)}'
            '${widget.sale.customerName == null ? '' : ' · ${widget.sale.customerName}'}',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
      content: SizedBox(
        width: 640,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Tick what is coming back.', style: TextStyle(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.separated(
                itemCount: widget.sale.cart.length,
                separatorBuilder: (_, _) => const SizedBox.shrink(),
                itemBuilder: (_, i) {
                  final item = widget.sale.cart[i];
                  final row = _rows[item.productId]!;
                  return _ReturnRow(
                    key: ValueKey(item.productId),
                    item: item,
                    row: row,
                    settings: widget.settings,
                    onChanged: () => setState(() {}),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _reason,
                    decoration: const InputDecoration(labelText: 'Reason'),
                    isExpanded: true,
                    items: [
                      for (final r in _reasons) DropdownMenuItem(value: r, child: Text(r)),
                    ],
                    onChanged: (v) => setState(() => _reason = v ?? _reason),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _refundMethod,
                    decoration: const InputDecoration(labelText: 'Give the money back by'),
                    items: [
                      for (final m in _refundMethods)
                        DropdownMenuItem(value: m, child: Text(refundMethodLabel(m))),
                    ],
                    onChanged: (v) => setState(() => _refundMethod = v ?? _refundMethod),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.only(top: 12),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant))),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_taxRefund > 0) ...[
                    _summaryLine('Goods', _subtotal),
                    _summaryLine('Tax', _taxRefund),
                  ],
                  if (_refund.storeCredit > 0)
                    _summaryLine('Back to their store credit', -_refund.storeCredit),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('To give back', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                      Text(
                        formatCurrency(_refund.handBack, widget.settings),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 20,
                          color: scheme.onSurface,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: scheme.error, fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        MoneyButton(
          busy: _saving,
          label: _anySelected ? 'Refund ${formatCurrency(_refund.handBack, widget.settings)}' : 'Refund',
          onPressed: _anySelected ? _submit : null,
        ),
      ],
    );
  }

  Widget _summaryLine(String label, double value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label),
          Text(formatCurrency(value, widget.settings)),
        ],
      ),
    );
  }
}

/// " kg" for something sold by the kilo; nothing for a plain count, where
/// "2 unit" says no more than "2".
String _unit(String unit) => unit.isEmpty || unit == 'unit' ? '' : ' $unit';

class _RowState {
  _RowState({required this.maxQty, required this.qty, required this.addToStock});
  double maxQty;
  double qty;
  bool addToStock;
}

class _ReturnRow extends StatefulWidget {
  const _ReturnRow({
    super.key,
    required this.item,
    required this.row,
    required this.settings,
    required this.onChanged,
  });

  final CartItem item;
  final _RowState row;
  final StoreSettings settings;
  final VoidCallback onChanged;

  @override
  State<_ReturnRow> createState() => _ReturnRowState();
}

class _ReturnRowState extends State<_ReturnRow> {
  late final _qty = TextEditingController(text: _text(widget.row.qty));

  @override
  void dispose() {
    _qty.dispose();
    super.dispose();
  }

  String _text(double n) => n == 0 ? '' : formatQuantity(n, isWeighed: widget.item.isWeighed);

  /// The box always shows the quantity that will be refunded: ticking the line
  /// fills it in, and typing more than was sold falls back to what was sold.
  void _set(double wanted, {bool typed = false}) {
    final n = wanted.clamp(0, widget.row.maxQty).toDouble();
    widget.row.qty = n;
    if (!typed || wanted > widget.row.maxQty) {
      _qty.text = _text(n);
      _qty.selection = TextSelection.collapsed(offset: _qty.text.length);
    }
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final item = widget.item;
    final row = widget.row;
    final gone = row.maxQty <= 0;
    final small = TextStyle(color: scheme.onSurfaceVariant, fontSize: 13);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Checkbox(value: row.qty > 0, onChanged: gone ? null : (v) => _set((v ?? false) ? row.maxQty : 0)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name, style: const TextStyle(fontWeight: FontWeight.w500)),
                Text(
                  gone
                      ? 'Already returned'
                      : '${formatQuantity(row.maxQty, isWeighed: item.isWeighed)}${_unit(item.unitOfMeasure)} sold · '
                          '${formatCurrency(item.price, widget.settings)} each',
                  style: small,
                ),
                if (row.qty > 0)
                  InkWell(
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    onTap: () {
                      row.addToStock = !row.addToStock;
                      widget.onChanged();
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ExcludeFocus(
                          child: Checkbox(
                            visualDensity: VisualDensity.compact,
                            value: row.addToStock,
                            onChanged: (v) {
                              row.addToStock = v ?? true;
                              widget.onChanged();
                            },
                          ),
                        ),
                        Text('Put back in stock', style: small),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            width: 92,
            child: TextField(
              controller: _qty,
              enabled: !gone,
              textAlign: TextAlign.center,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(hintText: '0'),
              onChanged: (v) => _set(double.tryParse(v) ?? 0, typed: true),
            ),
          ),
          SizedBox(
            width: 96,
            child: Text(
              row.qty > 0 ? formatCurrency(row.qty * item.price, widget.settings) : '',
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
