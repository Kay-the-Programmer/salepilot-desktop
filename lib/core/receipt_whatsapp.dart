/// A receipt as a short WhatsApp message: items, totals, how it was paid.
/// Line for line the web's `utils/receiptWhatsApp.ts`.
library;

import '../data/models/sale.dart';
import '../data/models/store_settings.dart';
import '../shared/currency.dart';
import 'receipt_escpos.dart';

String receiptWhatsAppText(Sale sale, StoreSettings settings, {String? attendedBy}) {
  String m(double n) => formatCurrency(n, settings);
  final served = attendedBy ?? sale.attendedBy ?? '';
  final paid = sale.payments.map((p) => '${p.method} ${m(p.amount)}').join(', ');
  return [
    '*${settings.storeName.isEmpty ? 'Receipt' : settings.storeName}*',
    'Receipt ${receiptCode(sale.transactionId)} · ${_when(sale.timestamp)}',
    '',
    for (final i in sale.cart) '${formatQuantity(i.quantity, isWeighed: i.isWeighed)} × ${i.name} — ${m(i.lineTotal)}',
    '',
    if (sale.discount > 0) 'Discount: −${m(sale.discount)}',
    if (sale.tax > 0) 'VAT: ${m(sale.tax)}',
    '*Total: ${m(sale.total)}*',
    if (paid.isNotEmpty) 'Paid: $paid',
    if ((sale.changeDue ?? 0) > 0) 'Change: ${m(sale.changeDue!)}',
    if (sale.paymentStatus != 'paid' && sale.balanceDue > 0) 'Balance due: ${m(sale.balanceDue)}',
    if (served.isNotEmpty) 'Served by $served',
    '',
    'Thank you for shopping with us!',
  ].join('\n');
}

/// The wa.me link carrying the receipt, or null when the sale has no usable
/// phone number.
String? receiptWhatsAppLink(Sale sale, StoreSettings settings, {String? attendedBy}) {
  final digits = (sale.customerPhone ?? '').replaceAll(RegExp(r'\D'), '');
  if (digits.length < 9) return null;
  final intl = digits.length == 9
      ? '260$digits'
      : digits.length == 10 && digits.startsWith('0')
          ? '260${digits.substring(1)}'
          : digits;
  final text = Uri.encodeComponent(receiptWhatsAppText(sale, settings, attendedBy: attendedBy));
  return 'https://wa.me/$intl?text=$text';
}

String _when(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}
