import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../data/models/customer_order.dart';
import '../../data/models/store_settings.dart';

/// Table tents: one A5-ish card per code, for the venue to cut out and stand
/// on the tables.
///
/// One page per code so a venue can reprint a single table without reprinting
/// the room, and large QR squares because these are read across a table in low
/// light by whatever phone the customer happens to have.
Future<pw.Document> buildTableTentsPdf(
  List<QrOrderCode> codes,
  StoreSettings settings, {
  String? welcomeMessage,
}) async {
  final doc = pw.Document();

  for (final code in codes) {
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(
          PdfPageFormat.a5.width,
          PdfPageFormat.a5.height,
          marginAll: 1.2 * PdfPageFormat.cm,
        ),
        build: (ctx) => pw.Column(
          mainAxisAlignment: pw.MainAxisAlignment.center,
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Text(
              settings.storeName,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              code.label,
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 18),
            pw.Text(
              'Scan to see the menu and order',
              style: const pw.TextStyle(fontSize: 13),
            ),
            pw.SizedBox(height: 12),
            pw.Container(
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(width: 0.8),
                borderRadius: pw.BorderRadius.circular(8),
              ),
              child: pw.BarcodeWidget(
                data: code.url,
                barcode: pw.Barcode.qrCode(),
                width: 190,
                height: 190,
                drawText: false,
              ),
            ),
            pw.SizedBox(height: 12),
            pw.Text(
              'Points on every order. Tell us your birthday for a treat.',
              textAlign: pw.TextAlign.center,
              style: const pw.TextStyle(fontSize: 10),
            ),
            if (welcomeMessage != null && welcomeMessage.trim().isNotEmpty) ...[
              pw.SizedBox(height: 6),
              pw.Text(
                welcomeMessage.trim(),
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
              ),
            ],
            pw.SizedBox(height: 10),
            // The address in plain text as well, for a phone whose camera
            // cannot read the square.
            pw.Text(
              code.url,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
            ),
          ],
        ),
      ),
    );
  }

  return doc;
}
