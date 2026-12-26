import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/app_prefs.dart';
import '../../core/receipt_escpos.dart';
import '../../data/models/sale.dart';
import '../../data/models/store_settings.dart';
import '../../data/services/zra_receipt.dart';
import '../../shared/currency.dart';
import '../../core/tax/tax_label.dart';

/// Thermal receipt, sized to the roll actually loaded in the printer.
///
/// The width is not cosmetic: an 80mm layout sent to a 58mm roll loses the
/// right-hand column, and that is the column holding the prices.
Future<pw.Document> buildReceiptPdf(
  Sale sale,
  StoreSettings settings, {
  /// Cashier who rang the sale up. The web receipt prints this as "Attended By"
  /// (server-stamped from `sales.attended_by`); on the desktop the till knows
  /// who is signed in, so we print the same line for the same sale.
  String? attendedBy,
  ReceiptPaperWidth paperWidth = ReceiptPaperWidth.mm80,
  ZraReceipt? fiscal,
}) async {
  final doc = pw.Document();

  doc.addPage(
    pw.Page(
      // A narrow roll needs the margin back as printable width, so it tightens
      // with the paper rather than staying at the 80mm figure.
      pageFormat: PdfPageFormat(
        paperWidth.millimetres * PdfPageFormat.mm,
        double.infinity,
        marginAll: paperWidth == ReceiptPaperWidth.mm58 ? 5 : 8,
      ),
      build: (ctx) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            pw.Center(
              child: pw.Text(
                settings.storeName,
                style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
              ),
            ),
            if (settings.address != null)
              pw.Center(child: pw.Text(settings.address!, style: const pw.TextStyle(fontSize: 8))),
            if (settings.phone != null)
              pw.Center(child: pw.Text(settings.phone!, style: const pw.TextStyle(fontSize: 8))),
            if ((settings.tpin ?? '').isNotEmpty)
              pw.Center(child: pw.Text('TPIN: ${settings.tpin}', style: const pw.TextStyle(fontSize: 8))),
            pw.SizedBox(height: 6),
            _divider(),
            pw.SizedBox(height: 4),
            _kv('Receipt No', receiptCode(sale.transactionId)),
            _kv('Date', _formatDateTime(sale.timestamp)),
            if (sale.customerName != null) _kv('Customer', sale.customerName!),
            if (attendedBy != null && attendedBy.isNotEmpty)
              _kv('Attended By', attendedBy),
            pw.SizedBox(height: 6),
            _divider(),
            ...sale.cart.map((item) => _itemRow(item, settings)),
            _divider(),
            _totalLine('Subtotal', sale.subtotal, settings),
            if (sale.discount > 0) _totalLine('Discount', -sale.discount, settings),
            if (sale.tax > 0)
              _totalLine(
                taxLineLabel(
                  netOfGoods: sale.subtotal - sale.discount,
                  tax: sale.tax,
                  settings: settings,
                ),
                sale.tax,
                settings,
              ),
            // The same split the thermal receipt prints, for the same reason:
            // a customer reclaiming tax needs to see which class applied.
            if (sale.tax > 0 && (sale.taxBreakdown?.length ?? 0) > 1)
              ...sale.taxBreakdown!.map(
                (row) => _totalLine(
                  '   ${receiptClassLabel(row)}',
                  row.tax,
                  settings,
                ),
              ),
            if (sale.storeCreditUsed > 0) _totalLine('Store credit', -sale.storeCreditUsed, settings),
            pw.SizedBox(height: 2),
            _totalLine('TOTAL', sale.total, settings, bold: true, size: 12),
            pw.SizedBox(height: 6),
            if (sale.payments.isNotEmpty)
              ...sale.payments.expand((p) => [
                    _kv(p.method, formatCurrency(p.amount, settings),
                        small: true),
                    if ((p.reference ?? '').trim().isNotEmpty)
                      _kv('  Ref', p.reference!.trim(), small: true),
                  ]),
            if (sale.cashReceived != null)
              _kv('Cash received', formatCurrency(sale.cashReceived!, settings), small: true),
            if (sale.changeDue != null && sale.changeDue! > 0)
              _kv('Change due', formatCurrency(sale.changeDue!, settings), small: true),
            if (fiscal != null) ..._zraBlock(fiscal),
            pw.SizedBox(height: 10),
            _divider(),
            pw.SizedBox(height: 8),
            pw.Center(
              child: pw.Text(
                settings.receiptFooter ?? 'Thank you for your business!',
                style: const pw.TextStyle(fontSize: 8),
                textAlign: pw.TextAlign.center,
              ),
            ),
          ],
        );
      },
    ),
  );

  return doc;
}

/// The ZRA Smart Invoice block, the same fields as the thermal receipt. ZRA
/// requires the number on the receipt; before it exists the paper says so.
List<pw.Widget> _zraBlock(ZraReceipt fiscal) {
  const small = pw.TextStyle(fontSize: 8);
  pw.Widget pair(String label, String value) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [pw.Text(label, style: small), pw.Text(value, style: small)],
      );
  return [
    pw.SizedBox(height: 8),
    pw.Center(
      child: pw.Text(
        'ZRA SMART INVOICE',
        style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
      ),
    ),
    if (fiscal.isFiled) ...[
      if (fiscal.sdcId != null) pair('SDC ID', fiscal.sdcId!),
      pair('Invoice No', fiscal.rcptNo!),
      if (fiscal.mrcNo != null) pair('MRC', fiscal.mrcNo!),
      if (fiscal.vsdcDate != null) pair('Date', fiscal.vsdcDate!),
      if (fiscal.intrlData != null) pw.Text('Internal data: ${fiscal.intrlData}', style: small),
      if (fiscal.rcptSign != null) pw.Text('Signature: ${fiscal.rcptSign}', style: small),
      if (fiscal.qrCodeUrl != null) ...[
        pw.SizedBox(height: 6),
        pw.Center(
          child: pw.BarcodeWidget(
            barcode: pw.Barcode.qrCode(),
            data: fiscal.qrCodeUrl!,
            width: 72,
            height: 72,
          ),
        ),
      ],
    ] else
      pw.Text('Invoice No pending with ZRA. Ask for a reprint to receive it.', style: small),
  ];
}

pw.Widget _divider() => pw.Container(height: 0.5, color: PdfColors.black);

pw.Widget _kv(String k, String v, {bool small = false}) {
  final size = small ? 8.0 : 9.0;
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 1),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(k, style: pw.TextStyle(fontSize: size)),
        pw.Text(v, style: pw.TextStyle(fontSize: size)),
      ],
    ),
  );
}

pw.Widget _itemRow(CartItem item, StoreSettings settings) {
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 2),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(item.name, style: const pw.TextStyle(fontSize: 9)),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              item.soldAs != null
                  ? '${item.soldAs} = ${formatQuantity(item.quantity, isWeighed: item.isWeighed)} units'
                  : '${formatQuantity(item.quantity, isWeighed: item.isWeighed)} × ${formatCurrency(item.price, settings)}',
              style: const pw.TextStyle(fontSize: 8),
            ),
            pw.Text(formatCurrency(item.lineTotal, settings), style: const pw.TextStyle(fontSize: 9)),
          ],
        ),
      ],
    ),
  );
}

pw.Widget _totalLine(String label, double amount, StoreSettings settings,
    {bool bold = false, double size = 9}) {
  final style = pw.TextStyle(
    fontSize: size,
    fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
  );
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 1),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(label, style: style),
        pw.Text(formatCurrency(amount, settings), style: style),
      ],
    ),
  );
}

String _formatDateTime(String iso) {
  try {
    final dt = DateTime.parse(iso).toLocal();
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  } catch (_) {
    return iso;
  }
}

/// The driver-path equivalent of `buildTestEscPos` — an alignment sheet for a
/// printer that renders pages rather than taking ESC/POS commands.
///
/// The ruler line is the point: on the correct roll it reaches the paper's edge
/// without wrapping, which is what makes a wrong width setting visible.
Future<pw.Document> buildTestPdf(ReceiptPaperWidth width, String printerLabel) async {
  final doc = pw.Document();
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat(
        width.millimetres * PdfPageFormat.mm,
        double.infinity,
        marginAll: width == ReceiptPaperWidth.mm58 ? 5 : 8,
      ),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          pw.Center(
            child: pw.Text('SalePilot',
                style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
          ),
          pw.SizedBox(height: 4),
          pw.Center(child: pw.Text('Printer test', style: const pw.TextStyle(fontSize: 9))),
          pw.SizedBox(height: 8),
          pw.Text('Printer: $printerLabel', style: const pw.TextStyle(fontSize: 8)),
          pw.Text('Paper: ${width.label}', style: const pw.TextStyle(fontSize: 8)),
          pw.SizedBox(height: 8),
          pw.Text(
            List.filled(width == ReceiptPaperWidth.mm58 ? 32 : 46, '-').join(),
            style: const pw.TextStyle(fontSize: 9),
          ),
          pw.SizedBox(height: 4),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('Left', style: const pw.TextStyle(fontSize: 9)),
              pw.Text('Right', style: const pw.TextStyle(fontSize: 9)),
            ],
          ),
          pw.SizedBox(height: 12),
          pw.Center(
            child: pw.Text(
              'If both words are on the paper and the\ndashed line does not wrap, this printer\nis ready.',
              textAlign: pw.TextAlign.center,
              style: const pw.TextStyle(fontSize: 8),
            ),
          ),
          pw.SizedBox(height: 16),
        ],
      ),
    ),
  );
  return doc;
}
