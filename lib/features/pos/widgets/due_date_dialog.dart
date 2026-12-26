import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// A calendar day as the server stores it, e.g. `2027-01-09`.
String isoDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// How late or how soon a debt is due. Null when the sale has no due date.
String? dueLabel(String? dueDate, DateTime now) {
  final due = DateTime.tryParse(dueDate ?? '');
  if (due == null) return null;
  // Counted in UTC days, so a clock change cannot make a day 23 hours long.
  final day = due.isUtc && (dueDate ?? '').contains('T') ? due.toLocal() : due;
  final days = DateTime.utc(day.year, day.month, day.day)
      .difference(DateTime.utc(now.year, now.month, now.day))
      .inDays;
  if (days == 0) return 'due today';
  if (days < 0) return '${-days} ${days == -1 ? 'day' : 'days'} overdue';
  return 'due in $days ${days == 1 ? 'day' : 'days'}';
}

/// Confirms a sale on credit and asks when the customer will pay.
///
/// Nothing is chosen for the cashier: a date nobody chose is a date nobody
/// promised. Answers the day, or null when the sale is called off.
class DueDateDialog extends StatefulWidget {
  const DueDateDialog({super.key, required this.customerName, required this.amount, this.soldOn});

  final String customerName;
  final String amount;

  /// The day of the sale when it is not today; the days count from it.
  final DateTime? soldOn;

  static Future<DateTime?> show(BuildContext context, {required String customerName, required String amount, DateTime? soldOn}) =>
      showDialog<DateTime>(
        context: context,
        builder: (_) => DueDateDialog(customerName: customerName, amount: amount, soldOn: soldOn),
      );

  @override
  State<DueDateDialog> createState() => _DueDateDialogState();
}

class _DueDateDialogState extends State<DueDateDialog> {
  static const _presets = [7, 14, 30];
  late final DateTime _today = DateUtils.dateOnly(widget.soldOn ?? DateTime.now());
  DateTime? _due;
  bool _closed = false;

  Future<void> _pick() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _due ?? _today,
      firstDate: _today,
      lastDate: DateUtils.addDaysToDate(_today, 731),
      helpText: 'When will they pay?',
    );
    if (picked != null && mounted) setState(() => _due = picked);
  }

  void _close(DateTime? due) {
    if (_closed) return;
    _closed = true;
    Navigator.pop(context, due);
  }

  @override
  Widget build(BuildContext context) {
    final words = MaterialLocalizations.of(context);
    final due = _due;
    final other = due != null && !_presets.any((d) => DateUtils.addDaysToDate(_today, d) == due);
    return AlertDialog(
      title: const Text('Charge to account?'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.amount} will be added to ${widget.customerName}\'s account. '
              'No payment is being taken now.',
            ),
            const SizedBox(height: 16),
            const Text('When will they pay?', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final days in _presets)
                  ChoiceChip(
                    label: Text('$days days'),
                    selected: due == DateUtils.addDaysToDate(_today, days),
                    onSelected: (_) => setState(() => _due = DateUtils.addDaysToDate(_today, days)),
                  ),
                ChoiceChip(
                  avatar: const Icon(Symbols.calendar_today_rounded, size: 16),
                  showCheckmark: false,
                  label: const Text('Pick a date'),
                  selected: other,
                  onSelected: (_) => _pick(),
                ),
              ],
            ),
            if (due != null) ...[
              const SizedBox(height: 12),
              Text('Due ${words.formatMediumDate(due)} ${due.year}'),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => _close(null), child: const Text('Cancel')),
        FilledButton(
          onPressed: due == null ? null : () => _close(due),
          child: const Text('Charge to account'),
        ),
      ],
    );
  }
}
