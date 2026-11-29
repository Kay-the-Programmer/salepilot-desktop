import 'package:flutter/material.dart';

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
      Icons.receipt_long_outlined,
    ),
    ReceiptMode.print: (
      'Print automatically',
      'Sends it straight to the printer and moves to the next sale.',
      Icons.print_outlined,
    ),
    ReceiptMode.skip: (
      'Skip the receipt',
      'Confirms the sale only. The receipt stays one tap away if asked for.',
      Icons.flash_on_outlined,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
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
            return Padding(
              padding: const EdgeInsets.only(bottom: AppTokens.s2),
              child: InkWell(
                onTap: () => setState(() => _mode = e.key),
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                child: Container(
                  padding: const EdgeInsets.all(AppTokens.s3),
                  decoration: BoxDecoration(
                    color: selected ? scheme.primary.withValues(alpha: 0.08) : null,
                    borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                    border: Border.all(
                      color: selected ? scheme.primary : scheme.outlineVariant,
                      width: selected ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      // The whole row is the target; a tick reads more clearly
                      // than a radio at this size (and Radio's group API is
                      // deprecated in this Flutter version).
                      Icon(
                        selected ? Icons.check_circle : Icons.circle_outlined,
                        size: 20,
                        color: selected ? scheme.primary : scheme.outlineVariant,
                      ),
                      const SizedBox(width: AppTokens.s3),
                      Icon(icon, size: 20, color: selected ? scheme.primary : scheme.onSurfaceVariant),
                      const SizedBox(width: AppTokens.s3),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                                color: selected ? scheme.primary : scheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant, height: 1.35),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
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
