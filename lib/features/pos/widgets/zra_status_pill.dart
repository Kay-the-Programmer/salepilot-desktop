import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/services/zra_bridge.dart';
import '../../../shared/app_ui.dart';

/// ZRA's standing on the top bar, and nothing when there is nothing to say.
///
/// A shop that does not file with ZRA should never see this, which is why
/// [ZraPhase.off] renders an empty box rather than a grey "not configured"
/// chip: most SalePilot shops are not VAT-registered, and a permanent reminder
/// of a tax regime that does not apply to them is noise on a screen where
/// every pixel is someone's working day.
class ZraStatusPill extends ConsumerWidget {
  const ZraStatusPill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(zraStatusProvider).asData?.value ?? const ZraStatus();
    if (status.phase == ZraPhase.off) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final config = _config(status, scheme);

    return Padding(
      padding: const EdgeInsets.only(right: AppTokens.s2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => const ZraStatusDialog(),
          ),
          borderRadius: BorderRadius.circular(AppTokens.radiusXl),
          child: Tooltip(
            message: config.tooltip,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: config.bg,
                borderRadius: BorderRadius.circular(AppTokens.radiusXl),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (status.phase == ZraPhase.filing)
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        valueColor: AlwaysStoppedAnimation(config.fg),
                      ),
                    )
                  else
                    Icon(config.icon, size: 14, color: config.fg),
                  const SizedBox(width: 7),
                  Text(
                    config.label,
                    style: TextStyle(
                      color: config.fg,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  _PillConfig _config(ZraStatus s, ColorScheme scheme) {
    switch (s.phase) {
      // Outranks everything else: these will not clear by themselves.
      case ZraPhase.attention:
        return _PillConfig(
          bg: scheme.error.withValues(alpha: 0.14),
          fg: scheme.error,
          icon: Symbols.gpp_maybe_rounded,
          label: 'ZRA · ${s.rejected} refused',
          tooltip: 'ZRA refused ${s.rejected} invoice'
              '${s.rejected == 1 ? '' : 's'}. They will not be sent again on '
              'their own. Click to see what to do.',
        );
      case ZraPhase.unreachable:
        return _PillConfig(
          bg: scheme.error.withValues(alpha: 0.12),
          fg: scheme.error,
          icon: Symbols.link_off_rounded,
          label: 'ZRA offline${s.waiting > 0 ? ' · ${s.waiting}' : ''}',
          tooltip: s.lastError ??
              'The Smart Invoice device on this computer is not answering.',
        );
      case ZraPhase.filing:
        return _PillConfig(
          bg: scheme.primary.withValues(alpha: 0.10),
          fg: scheme.primary,
          icon: Symbols.verified_rounded,
          label: 'Filing with ZRA',
          tooltip: 'Sending invoices to ZRA.',
        );
      case ZraPhase.standby:
        // Deliberately quiet. This till is working perfectly; the filing is
        // simply another machine's job, and a cashier cannot do anything here.
        return _PillConfig(
          bg: scheme.surfaceContainerHighest,
          fg: scheme.onSurfaceVariant,
          icon: Symbols.verified_rounded,
          label: s.waiting > 0 ? 'ZRA · ${s.waiting} waiting' : 'ZRA on',
          tooltip: 'Invoices are filed by the till that has the Smart Invoice '
              'device. Click if that is this computer.',
        );
      case ZraPhase.clear:
      case ZraPhase.off:
        return _PillConfig(
          bg: AppTokens.brandSuccess.withValues(alpha: 0.12),
          fg: StatusChip.readable(AppTokens.brandSuccess, scheme.brightness),
          icon: Symbols.verified_rounded,
          label: s.waiting > 0 ? 'ZRA · ${s.waiting} waiting' : 'ZRA filed',
          tooltip: 'Every sale has been filed with ZRA.',
        );
    }
  }
}

class _PillConfig {
  _PillConfig({
    required this.bg,
    required this.fg,
    required this.icon,
    required this.label,
    required this.tooltip,
  });
  final Color bg;
  final Color fg;
  final IconData icon;
  final String label;
  final String tooltip;
}

/// What is happening with ZRA, said in sentences a shopkeeper can act on.
class ZraStatusDialog extends ConsumerWidget {
  const ZraStatusDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(zraStatusProvider).asData?.value ?? const ZraStatus();
    final scheme = Theme.of(context).colorScheme;

    return AlertDialog(
      title: const Text('ZRA Smart Invoice'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Line(label: 'Waiting to be filed', value: '${status.waiting}'),
            _Line(label: 'Refused by ZRA', value: '${status.rejected}'),
            _Line(label: 'Filed from this computer', value: '${status.filedHere}'),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        status.isFiscalDevice ? Symbols.print_rounded : Symbols.devices_other_rounded,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          status.isFiscalDevice
                              ? 'The Smart Invoice device is on this computer, '
                                  'so this till files the shop’s invoices.'
                              : 'The Smart Invoice device is not on this '
                                  'computer. Another till files the invoices.',
                          style: const TextStyle(fontSize: 14, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'ZRA’s Smart Invoice device is a program installed on '
                    'one computer in the shop. Only that computer can send '
                    'invoices to ZRA. Every sale is kept and filed in turn: '
                    'nothing is lost while it waits.',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: Icon(
                        status.isFiscalDevice ? Symbols.cancel_rounded : Symbols.check_circle_rounded,
                        size: 16,
                      ),
                      label: Text(
                        status.isFiscalDevice
                            ? 'It is not on this computer'
                            : 'It is on this computer',
                      ),
                      onPressed: () => ref
                          .read(zraBridgeProvider)
                          .setFiscalDevice(!status.isFiscalDevice),
                    ),
                  ),
                ],
              ),
            ),
            if (status.rejected > 0) ...[
              const SizedBox(height: 12),
              _Note(
                color: scheme.error,
                text: 'ZRA refused ${status.rejected} invoice'
                    '${status.rejected == 1 ? '' : 's'}. The usual cause is a '
                    'product with no ZRA classification code. The shop owner '
                    'can see which ones, and fix and resend them, under '
                    'Settings → ZRA Smart Invoice in SalePilot on the web.',
              ),
            ],
            if (status.lastError != null) ...[
              const SizedBox(height: 12),
              _Note(color: scheme.error, text: status.lastError!),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => ref.read(zraBridgeProvider).tick(),
          child: const Text('Try now'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.color, required this.text});
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text, style: TextStyle(fontSize: 12, height: 1.4, color: color)),
    );
  }
}
