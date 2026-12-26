import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/app_prefs.dart';
import '../../../core/theme.dart';

/// Lets the till decide what happens the moment a sale completes.
///
/// A busy counter that never prints shouldn't have to dismiss a receipt dialog
/// on every customer; a counter with a printer shouldn't have to click Print.
/// The choice is per-machine (see [AppPrefs.receiptMode]), so two tills in the
/// same shop can differ.
class ReceiptOptionsDialog extends StatefulWidget {
  const ReceiptOptionsDialog({super.key, required this.current});

  final ReceiptMode current;

  /// Returns the chosen mode, or null if dismissed without choosing.
  static Future<ReceiptMode?> show(BuildContext context, ReceiptMode current) {
    return showDialog<ReceiptMode>(
      context: context,
      builder: (_) => ReceiptOptionsDialog(current: current),
    );
  }

  @override
  State<ReceiptOptionsDialog> createState() => _ReceiptOptionsDialogState();
}

class _ReceiptOptionsDialogState extends State<ReceiptOptionsDialog> {
  late ReceiptMode _mode = widget.current;

  static const _options = <ReceiptMode, (String, String, IconData)>{
    ReceiptMode.ask: (
      'Show the receipt',
      'Opens the receipt after each sale, to print or close.',
      Symbols.receipt_long_rounded,
    ),
    ReceiptMode.print: (
      'Print automatically',
      'Sends it straight to the printer and moves to the next sale.',
      Symbols.print_rounded,
    ),
    ReceiptMode.skip: (
      'Skip the receipt',
      'Confirms the sale only. The receipt stays one tap away if asked for.',
      Symbols.bolt_rounded,
    ),
  };

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('After each sale'),
      contentPadding: const EdgeInsets.fromLTRB(AppTokens.s4, AppTokens.s3, AppTokens.s4, 0),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: _options.entries.map((e) {
            final (title, subtitle, icon) = e.value;
            final selected = _mode == e.key;
            // The whole row is the target.
            return Padding(
              padding: const EdgeInsets.only(bottom: AppTokens.s1),
              child: ListTile(
                selected: selected,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusLg)),
                leading: Icon(icon, fill: selected ? 1 : 0),
                title: Text(title),
                subtitle: Text(subtitle),
                trailing: selected ? const Icon(Symbols.check_rounded) : null,
                onTap: () => setState(() => _mode = e.key),
              ),
            );
          }).toList(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_mode),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
