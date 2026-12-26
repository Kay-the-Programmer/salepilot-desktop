import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_prefs.dart';
import '../../core/theme.dart';
import '../auth/auth_controller.dart';
import '../pos/pos_data_controller.dart';
import '../pos/widgets/printer_settings_dialog.dart';
import '../pos/widgets/receipt_options_dialog.dart';
import '../../shared/app_ui.dart';

/// Settings for this till: the phone's Settings "Receipts" and "This device"
/// sections, in one place.
///
/// The shop's own settings (name, tax, tenders, the receipt's thank-you note)
/// are changed on the web or the phone: the server takes them as one whole
/// record, and this till does not hold every field of it, so saving them
/// from here could blank the ones it does not know about.
class TillSettingsScreen extends ConsumerStatefulWidget {
  const TillSettingsScreen({super.key});

  static Future<void> show(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TillSettingsScreen()));

  @override
  ConsumerState<TillSettingsScreen> createState() => _TillSettingsScreenState();
}

class _TillSettingsScreenState extends ConsumerState<TillSettingsScreen> {
  static const _modeLabel = {
    ReceiptMode.ask: 'Show the receipt',
    ReceiptMode.print: 'Print it straight away',
    ReceiptMode.skip: 'Neither. The receipt stays one tap away',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final prefs = ref.watch(appPrefsProvider);
    final settings = ref.watch(posDataProvider.select((s) => s.settings));
    final note = settings?.receiptFooter;

    Widget section(String title, List<Widget> children) => Padding(
          padding: const EdgeInsets.only(bottom: AppTokens.s6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SectionLabel(title),
            const SizedBox(height: AppTokens.s2),
            Card(child: Column(children: children)),
          ]),
        );

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(title: const Text('Settings')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(AppTokens.s6),
            children: [
              section('Receipts', [
                ListTile(
                  leading: const Icon(Symbols.receipt_long_rounded),
                  title: const Text('After a sale'),
                  subtitle: Text(_modeLabel[prefs.receiptMode] ?? ''),
                  trailing: const Icon(Symbols.chevron_right_rounded),
                  onTap: () async {
                    final chosen = await ReceiptOptionsDialog.show(context, prefs.receiptMode);
                    if (chosen == null) return;
                    await prefs.setReceiptMode(chosen);
                    if (mounted) setState(() {});
                  },
                ),
                ListTile(
                  leading: const Icon(Symbols.format_quote_rounded),
                  title: const Text('Thank-you note'),
                  subtitle: Text(note == null || note.isEmpty ? 'None' : note),
                  trailing: Text('Change on the web', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                ),
              ]),
              section('This device', [
                ListTile(
                  leading: const Icon(Symbols.print_rounded),
                  title: const Text('Receipt printer'),
                  subtitle: const Text('Printer, paper size and the cash drawer'),
                  trailing: const Icon(Symbols.chevron_right_rounded),
                  onTap: () => PrinterSettingsDialog.show(context),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
