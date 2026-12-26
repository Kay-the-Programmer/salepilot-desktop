import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme.dart';
import '../../data/api/api_client.dart';
import '../../data/models/owing.dart';
import '../../data/models/store_settings.dart';
import '../../data/repositories/collect_repository.dart';
import '../../shared/currency.dart';
import '../../shared/app_ui.dart';

/// Receive payment: the web's `ReceiveCustomerPaymentModal` and the phone's
/// sheet, field for field.
///
///   Paying now (pre-filled with all they owe) · Paid by · Date · Reference
///   Settles: which sales it pays, oldest first
///   [Receive K…]
class ReceivePaymentDialog extends ConsumerStatefulWidget {
  const ReceivePaymentDialog({super.key, required this.customer, required this.settings});

  final OwingCustomer customer;
  final StoreSettings settings;

  /// Returns true when the payment was taken.
  static Future<bool> show(BuildContext context, OwingCustomer customer, StoreSettings settings) async =>
      await showDialog<bool>(
        context: context,
        builder: (_) => ReceivePaymentDialog(customer: customer, settings: settings),
      ) ??
      false;

  @override
  ConsumerState<ReceivePaymentDialog> createState() => _ReceivePaymentDialogState();
}

class _ReceivePaymentDialogState extends ConsumerState<ReceivePaymentDialog> {
  late final TextEditingController _amount;
  final _reference = TextEditingController();
  late String _method;
  DateTime _date = DateTime.now();
  bool _saving = false;
  String? _error;

  OwingCustomer get _c => widget.customer;
  String _money(double v) => formatCurrency(v, widget.settings);

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(text: _c.owed.toStringAsFixed(2));
    final methods = widget.settings.effectiveMethods;
    _method = methods.isNotEmpty ? methods.first.name : 'Cash';
  }

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  double get _value => ((double.tryParse(_amount.text.trim()) ?? 0) * 100).roundToDouble() / 100;

  Future<void> _submit() async {
    if (_saving || settlementInvalid(_value, _c.owed)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final res = await ref.read(collectRepositoryProvider).receive(
            customerId: _c.customerId,
            amount: _value,
            method: _method,
            saleIds: _c.invoices.map((i) => i.saleId).toList(),
            date: _date,
            reference: _reference.text,
          );
      if (!mounted) return;
      final n = res.applied;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          'Received ${_money(_value)} — $n invoice${n == 1 ? '' : 's'} updated'
          '${res.remainingOwed > 0 ? ', ${_money(res.remainingOwed)} still owed' : ', all paid up'}.',
        ),
      ));
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.statusCode == null
            ? 'No connection. Try again when you are back online.'
            : e.statusCode == 409
                ? 'The books are closed for that period, so this cannot be recorded. Ask whoever keeps them.'
                : e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not record the payment.';
      });
    }
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 6),
        child: SectionLabel(text),
      );

  String _short(String raw, DateFormat f) {
    final d = DateTime.tryParse(raw);
    return d == null ? raw : f.format(d.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final allocation = allocatePayment(_c.invoices, _value);
    final over = _value > _c.owed + 0.005;
    final invalid = settlementInvalid(_value, _c.owed);
    final f = DateFormat.yMMMd();

    return AlertDialog(
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Receive payment'),
        Text('${_c.name} owes ${_money(_c.owed)}',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
      ]),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            _label('Paying now'),
            TextField(
              controller: _amount,
              autofocus: true,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*(\.\d{0,2})?'))],
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
            ),
            if (over)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('That is more than they owe (${_money(_c.owed)}).',
                    style: TextStyle(color: scheme.error, fontSize: 12)),
              ),
            _label('Paid by'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final m in widget.settings.effectiveMethods)
                ChoiceChip(
                  label: Text(m.name),
                  selected: m.name == _method,
                  onSelected: (_) => setState(() => _method = m.name),
                ),
            ]),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _label('Date'),
                  PickerField(
                    icon: Symbols.calendar_today_rounded,
                    hint: '',
                    value: f.format(_date),
                    onTap: () async {
                      final picked = await showDatePicker(
                          context: context, initialDate: _date, firstDate: DateTime(2020), lastDate: DateTime.now());
                      if (picked != null) setState(() => _date = picked);
                    },
                  ),
                ]),
              ),
              const SizedBox(width: AppTokens.s3),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _label('Reference'),
                  TextField(controller: _reference, decoration: const InputDecoration(hintText: 'Optional')),
                ]),
              ),
            ]),
            _label('Pays off, oldest first'),
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              ),
              child: Column(children: [
                for (final a in allocation)
                  Opacity(
                    opacity: a.take <= 0 ? 0.5 : 1,
                    child: ListTile(
                      dense: true,
                      title: Text(a.invoice.saleId, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${_short(a.invoice.soldAt, f)}'
                          '${a.invoice.dueDate != null ? ' · due ${_short(a.invoice.dueOn, f)}' : ''}'),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(_money(a.take), style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(
                            a.take >= a.invoice.owed - 0.004 && a.take > 0
                                ? 'paid in full'
                                : a.take > 0
                                    ? 'of ${_money(a.invoice.owed)}'
                                    : 'not this time',
                            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ),
              ]),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, style: TextStyle(color: scheme.error)),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        MoneyButton(
          onPressed: invalid || _saving ? null : _submit,
          busy: _saving,
          label: _value > 0 ? 'Receive ${_money(_value)}' : 'Receive payment',
        ),
      ],
    );
  }
}
