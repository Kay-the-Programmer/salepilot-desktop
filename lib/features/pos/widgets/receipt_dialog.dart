import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../app_providers.dart';
import '../../../core/receipt_escpos.dart';
import '../../../core/receipt_printer.dart';
import '../../../core/receipt_whatsapp.dart';
import '../../../core/url_launcher.dart';
import '../../../core/theme.dart';
import '../../../data/models/sale.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';
import '../../../core/tax/tax_label.dart';
import '../../../shared/app_ui.dart';

class ReceiptDialog extends StatelessWidget {
  const ReceiptDialog({super.key, required this.sale, required this.settings, this.attendedBy});
  final Sale sale;
  final StoreSettings settings;

  /// Cashier name printed as "Attended By", matching the web receipt.
  final String? attendedBy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 680),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _HeaderBanner(sale: sale, settings: settings),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: AppTokens.s6, vertical: AppTokens.s2),
                children: [
                  _meta(context, sale),
                  const SizedBox(height: AppTokens.s3),
                  _itemsCard(context, sale, settings, scheme),
                  const SizedBox(height: AppTokens.s3),
                  _totalsCard(context, sale, settings, scheme),
                ],
              ),
            ),
            _Actions(sale: sale, settings: settings, attendedBy: attendedBy),
          ],
        ),
      ),
    );
  }

  Widget _meta(BuildContext context, Sale sale) => Text(
    'Receipt ${receiptCode(sale.transactionId)} · ${_formatDt(sale.timestamp)}',
    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
  );

  Widget _itemsCard(BuildContext ctx, Sale sale, StoreSettings settings, ColorScheme scheme) {
    return Column(
      children: [
        for (final item in sale.cart)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.name, style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14)),
                      Text(
                        '${formatQuantity(item.quantity, isWeighed: item.isWeighed)} × '
                        '${formatCurrency(item.price, settings)}',
                        style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppTokens.s3),
                Text(
                  formatCurrency(item.lineTotal, settings),
                  style: const TextStyle(
                    fontWeight: FontWeight.w500,
                    fontSize: 14,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _totalsCard(BuildContext ctx, Sale sale, StoreSettings settings, ColorScheme scheme) {
    Widget row(String l, double v, {Color? color, bool emphasis = false}) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: emphasis ? 6 : 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              l,
              style: TextStyle(
                color: color ?? (emphasis ? scheme.onSurface : scheme.onSurfaceVariant),
                fontSize: emphasis ? 16 : 14,
                fontWeight: emphasis ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
            Text(
              formatCurrency(v, settings),
              style: TextStyle(
                color: color ?? scheme.onSurface,
                fontSize: emphasis ? 18 : 14,
                fontWeight: emphasis ? FontWeight.w700 : FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Column(
        children: [
          row('Subtotal', sale.subtotal),
          if (sale.discount > 0)
            row('Discount', -sale.discount, color: StatusChip.readable(AppTokens.brandSuccess, scheme.brightness)),
          if (sale.tax > 0)
            row(taxLineLabel(netOfGoods: sale.subtotal - sale.discount, tax: sale.tax, settings: settings), sale.tax),
          if (sale.storeCreditUsed > 0) row('Store credit', -sale.storeCreditUsed, color: scheme.primary),
          row('Total', sale.total, emphasis: true),
          if (sale.cashReceived != null) row('Cash received', sale.cashReceived!),
        ],
      ),
    );
  }

  static String _formatDt(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
    } catch (_) {
      return iso;
    }
  }
}

/// The sale went through and, for cash, what to hand back. The change is the
/// one number the cashier needs in this second, so it is the biggest thing here.
class _HeaderBanner extends StatelessWidget {
  const _HeaderBanner({required this.sale, required this.settings});
  final Sale sale;
  final StoreSettings settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final green = StatusChip.readable(AppTokens.brandSuccess, theme.brightness);
    final change = sale.changeDue ?? 0;
    final paid =
        '${formatCurrency(sale.total, settings)} · ${sale.cart.length} item${sale.cart.length == 1 ? '' : 's'}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppTokens.s6, AppTokens.s5, AppTokens.s3, AppTokens.s3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Icon(Symbols.check_circle_rounded, fill: 1, color: green, size: 28),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Sale completed', style: theme.dialogTheme.titleTextStyle),
                  Text(paid, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  if (change > 0) ...[
                    const SizedBox(height: AppTokens.s3),
                    Text('Change to give', style: theme.textTheme.bodyMedium),
                    Text(
                      formatCurrency(change, settings),
                      style: theme.textTheme.headlineLarge?.copyWith(
                        color: green,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Symbols.close_rounded),
            tooltip: 'Close',
          ),
        ],
      ),
    );
  }
}

class _Actions extends ConsumerWidget {
  const _Actions({required this.sale, required this.settings, this.attendedBy});
  final Sale sale;
  final StoreSettings settings;
  final String? attendedBy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final whatsApp = receiptWhatsAppLink(sale, settings, attendedBy: attendedBy);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppTokens.s6, AppTokens.s3, AppTokens.s6, AppTokens.s5),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          ),
          const SizedBox(width: AppTokens.s2),
          // Only for a sale with a number to send it to.
          if (whatsApp != null) ...[
            IconButton.outlined(
              icon: const Icon(Symbols.chat_rounded),
              tooltip: 'Send on WhatsApp to ${sale.customerPhone}',
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                if (!await openExternalUrl(whatsApp)) {
                  messenger.showSnackBar(const SnackBar(content: Text('Could not open WhatsApp')));
                }
              },
            ),
            const SizedBox(width: AppTokens.s2),
          ],
          Expanded(
            flex: 2,
            child: FilledButton.icon(
              icon: const Icon(Symbols.print_rounded),
              label: const Text('Print receipt'),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                final printer = ref.read(receiptPrinterProvider);
                try {
                  await printer.printReceipt(sale, settings, attendedBy: attendedBy);
                } on PrintFailure catch (e) {
                  messenger.showSnackBar(SnackBar(content: Text(e.message)));
                }
              },
            ),
          ),
        ],
      ),
    );
  }
}
