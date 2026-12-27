/// What is wrong with the catalogue, above the catalogue. The same file in
/// both Flutter apps, and the web's `NeedsLook.tsx`.
library;

import 'package:flutter/material.dart';

import '../../../core/stock/product_checks.dart';
import 'sheet_parts.dart';

/// How many products need a look, what is the matter, and one tap to put them
/// right one by one. Gone when there is nothing to fix.
class NeedsLook extends StatelessWidget {
  const NeedsLook({
    super.key,
    required this.issues,
    required this.showing,
    required this.onShow,
    required this.onFix,
  });

  final Map<String, ProductIssue> issues;

  /// The list below shows only these.
  final bool showing;
  final ValueChanged<bool> onShow;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) {
    if (issues.isEmpty) return const SizedBox.shrink();
    final counts = <IssueId, int>{};
    for (final i in issues.values) {
      counts[i.id] = (counts[i.id] ?? 0) + 1;
    }
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final losing =
        counts.containsKey(IssueId.loss) ||
        counts.containsKey(IssueId.extraZero);
    final warm = amber(theme.brightness);
    final n = issues.length;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: losing ? scheme.error.withValues(alpha: 0.07) : warm.fill,
        border: Border.all(
          color: losing ? scheme.error.withValues(alpha: 0.35) : warm.line,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  n == 1 ? '1 product needs a look' : '$n products need a look',
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  [
                    for (final id in IssueId.values)
                      if (counts[id] != null) '${counts[id]} ${id.label}',
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => onShow(!showing),
                  child: Text(
                    showing
                        ? 'Show all products'
                        : n == 1
                        ? 'Show it'
                        : 'Show them',
                  ),
                ),
                const SizedBox(width: 4),
                FilledButton(
                  style: const ButtonStyle(
                    minimumSize: WidgetStatePropertyAll(Size(48, 42)),
                  ),
                  onPressed: onFix,
                  child: Text(n == 1 ? 'Fix it' : 'Fix them'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
