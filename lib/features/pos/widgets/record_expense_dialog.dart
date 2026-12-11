import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/db/app_database.dart';
import '../../../data/models/expense.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';

/// Records money paid out of the till — transport, airtime, a delivery fee.
///
/// Available to anyone who may record an expense (the backend holds the line
/// via `expenses:record`). Field names match the web expense form: Date,
/// Description, Amount, Expense Account, Payment Method, Category,
/// Reference / Note.
class RecordExpenseDialog extends ConsumerStatefulWidget {
  const RecordExpenseDialog({super.key, required this.settings});

  final StoreSettings settings;

  static Future<void> show(BuildContext context, StoreSettings settings) {
    return showDialog<void>(
      context: context,
      builder: (_) => RecordExpenseDialog(settings: settings),
    );
  }

  @override
  ConsumerState<RecordExpenseDialog> createState() => _RecordExpenseDialogState();
}

class _RecordExpenseDialogState extends ConsumerState<RecordExpenseDialog> {
  final _descriptionCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _referenceCtrl = TextEditingController();

  ExpenseAccounts _accounts = const ExpenseAccounts();
  ExpenseAccount? _expenseAccount;
  ExpenseAccount? _paymentAccount;

  /// The store's own tender for this expense — the same list Settings offers
  /// and the till records on a sale. Null means "on account" (not paid yet),
  /// which posts to Accounts Payable instead of Cash.
  String? _paymentMethod;
  DateTime _date = DateTime.now();
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadAccounts();
  }

  @override
  void dispose() {
    _descriptionCtrl.dispose();
    _amountCtrl.dispose();
    _referenceCtrl.dispose();
    super.dispose();
  }

  /// Label for the "not paid yet" choice, which is not a tender at all — it
  /// puts the expense on Accounts Payable to settle later.
  static const _onAccount = 'On account (pay later)';

  /// The store's tenders plus the on-account option, in one list.
  List<String> get _tenderOptions =>
      [...widget.settings.effectiveMethods.map((m) => m.name), _onAccount];

  String? get _defaultMethod {
    final methods = widget.settings.effectiveMethods;
    return methods.isEmpty ? null : methods.first.name;
  }

  /// Which ledger account the money leaves.
  ///
  /// The chart of accounts only offers Cash and Accounts Payable as ways to pay
  /// (expenses.controller's PAYMENT_SUB_TYPES), so every tender that moves money
  /// now — cash, mobile money, bank — posts against Cash, and only "on account"
  /// posts to Payables. The tender's own name is recorded on the expense, so
  /// "paid by MTN" is not lost to that simplification.
  ExpenseAccount? _accountForMethod(ExpenseAccounts accounts, String? method) {
    if (accounts.paymentAccounts.isEmpty) return null;
    final wantPayable = method == _onAccount;
    for (final a in accounts.paymentAccounts) {
      final isPayable = a.name.toLowerCase().contains('payable');
      if (wantPayable == isPayable) return a;
    }
    return accounts.paymentAccounts.first;
  }

  Future<void> _loadAccounts() async {
    final accounts = await ref.read(expensesRepositoryProvider).loadAccounts();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _expenseAccount = accounts.expenseAccounts.isNotEmpty
          ? accounts.expenseAccounts.first
          : null;
      _paymentAccount = _accountForMethod(accounts, _defaultMethod);
      _paymentMethod = _defaultMethod;
      _loading = false;
    });
  }

  double? get _amount {
    final parsed = double.tryParse(_amountCtrl.text.trim());
    if (parsed == null || parsed <= 0) return null;
    return parsed;
  }

  bool get _canSubmit =>
      !_busy &&
      _amount != null &&
      _descriptionCtrl.text.trim().isNotEmpty &&
      _expenseAccount != null &&
      _paymentAccount != null;

  Future<void> _submit() async {
    // One click, one write. The flag below is only read when this dialog
    // rebuilds, a frame later, so a double-click still reaches this
    // callback twice. Checking it here is what actually stops it.
    if (_busy) return;
    if (!_canSubmit) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(expensesRepositoryProvider).recordExpense(
            description: _descriptionCtrl.text.trim(),
            amount: _amount!,
            expenseAccount: _expenseAccount!,
            paymentAccount: _paymentAccount!,
            date: _date,
            category: _expenseAccount!.name,
            reference: _referenceCtrl.text.trim(),
            paymentMethod: _paymentMethod,
          );
      // Best-effort immediate push; it stays queued if the till is offline.
      ref.read(syncEngineProvider).drain();
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            'Expense recorded · '
            '${formatCurrency(_amount!, widget.settings)}',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not save the expense: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 680),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _header(scheme),
            Divider(height: 1, color: scheme.outlineVariant),
            Flexible(
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.all(AppTokens.s8),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : _accounts.isEmpty
                      ? _noAccounts(scheme)
                      : _form(scheme),
            ),
            Divider(height: 1, color: scheme.outlineVariant),
            _footer(scheme),
          ],
        ),
      ),
    );
  }

  Widget _header(ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppTokens.s5, AppTokens.s4, AppTokens.s3, AppTokens.s4),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            ),
            child: Icon(Icons.receipt_long_outlined, size: 19, color: scheme.primary),
          ),
          const SizedBox(width: AppTokens.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Record expense',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                Text(
                  'Money paid out of the till',
                  style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded),
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  /// A store whose chart of accounts hasn't been set up can't post an expense —
  /// say so plainly rather than failing on submit.
  Widget _noAccounts(ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.all(AppTokens.s6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.account_balance_outlined, size: 36, color: scheme.outline),
          const SizedBox(height: AppTokens.s3),
          Text(
            'No expense accounts yet',
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppTokens.s2),
          Text(
            'Expense categories are set up in the Accounting Hub on the web '
            'app. Ask the store owner to add them, then reconnect this till.',
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _form(ColorScheme scheme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppTokens.s5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _descriptionCtrl,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Description',
              hintText: 'e.g. Taxi to the supplier',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: AppTokens.s4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _amountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
                  ],
                  decoration: InputDecoration(
                    labelText: 'Amount',
                    hintText: '0.00',
                    prefixText: '${widget.settings.currencySymbol} ',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: AppTokens.s3),
              Expanded(child: _dateField(scheme)),
            ],
          ),
          const SizedBox(height: AppTokens.s4),
          _accountField(
            label: 'Expense Account',
            value: _expenseAccount,
            options: _accounts.expenseAccounts,
            onChanged: (a) => setState(() => _expenseAccount = a),
          ),
          const SizedBox(height: AppTokens.s4),
          // Paid by — the store's OWN tenders, the same list the till offers,
          // plus "on account" for something bought on credit. The ledger
          // account it posts to is derived, not chosen: a cashier recording
          // petty cash shouldn't have to know the chart of accounts.
          DropdownButtonFormField<String>(
            initialValue: _tenderOptions.contains(_paymentMethod) ? _paymentMethod : null,
            decoration: const InputDecoration(labelText: 'Paid by', isDense: true),
            items: [
              for (final option in _tenderOptions)
                DropdownMenuItem(value: option, child: Text(option)),
            ],
            onChanged: (value) => setState(() {
              _paymentMethod = value;
              _paymentAccount = _accountForMethod(_accounts, value);
            }),
          ),
          const SizedBox(height: AppTokens.s4),
          TextField(
            controller: _referenceCtrl,
            decoration: const InputDecoration(
              labelText: 'Reference / Note',
              hintText: 'e.g. receipt number (optional)',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppTokens.s3),
            Text(_error!, style: TextStyle(color: scheme.error, fontSize: 12.5)),
          ],
          const SizedBox(height: AppTokens.s4),
          _recentExpenses(scheme),
        ],
      ),
    );
  }

  Widget _dateField(ColorScheme scheme) {
    return InkWell(
      onTap: () async {
        final picked = await showDatePicker(
          context: context,
          initialDate: _date,
          firstDate: DateTime.now().subtract(const Duration(days: 365)),
          lastDate: DateTime.now(),
        );
        if (picked != null) setState(() => _date = picked);
      },
      borderRadius: BorderRadius.circular(AppTokens.radiusSm),
      child: InputDecorator(
        decoration: const InputDecoration(labelText: 'Date'),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}',
              ),
            ),
            Icon(Icons.calendar_today_outlined, size: 15, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  Widget _accountField({
    required String label,
    required ExpenseAccount? value,
    required List<ExpenseAccount> options,
    required ValueChanged<ExpenseAccount?> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      initialValue: value?.id,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final a in options)
          DropdownMenuItem(
            value: a.id,
            child: Text(a.label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (id) => onChanged(
        options.where((a) => a.id == id).firstOrNull,
      ),
    );
  }

  /// What this till has recorded, with a marker for anything still queued —
  /// so the cashier can see their entry landed without leaving the POS.
  Widget _recentExpenses(ColorScheme scheme) {
    return StreamBuilder<List<ExpenseRow>>(
      stream: ref.read(expensesRepositoryProvider).watchRecent(limit: 5),
      builder: (context, snap) {
        final rows = snap.data ?? const <ExpenseRow>[];
        if (rows.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'RECORDED ON THIS TILL',
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: AppTokens.s2),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Icon(
                      row.synced == 1 ? Icons.cloud_done_outlined : Icons.cloud_queue,
                      size: 14,
                      color: row.synced == 1 ? scheme.outline : AppTokens.brandWarning,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        row.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                    Text(
                      formatCurrency(row.amount, widget.settings),
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _footer(ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.all(AppTokens.s4),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ),
          const SizedBox(width: AppTokens.s3),
          Expanded(
            flex: 2,
            child: FilledButton.icon(
              onPressed: _canSubmit ? _submit : null,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.check_rounded, size: 18),
              label: Text(_busy ? 'Saving…' : 'Save expense'),
              style: AppTheme.actionButton(scheme),
            ),
          ),
        ],
      ),
    );
  }
}
