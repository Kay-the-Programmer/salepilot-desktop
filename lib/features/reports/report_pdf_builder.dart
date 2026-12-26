import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../data/models/store_settings.dart';
import '../../shared/currency.dart';
import 'report_dashboard.dart';

pw.Document buildReportPdf({
  required StoreSettings settings,
  required ReportDashboard dashboard,
  required String dateRange,
}) {
  final doc = pw.Document();
  String fmt(double v) => v.toStringAsFixed(2);
  String money(double v) => formatCurrency(v, settings);

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (context) => [
        // Header
        pw.Center(
          child: pw.Text(
            'Sales Report',
            style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold),
          ),
        ),
        pw.SizedBox(height: 4),
        pw.Center(
          child: pw.Text(dateRange, style: const pw.TextStyle(fontSize: 12)),
        ),
        pw.SizedBox(height: 20),

        // KPIs
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400),
          children: [
            _tableRow('Total Revenue', money(dashboard.totalRevenue)),
            _tableRow('Net Profit', money(dashboard.totalProfit)),
            _tableRow('Transactions', '${dashboard.totalTransactions}'),
            _tableRow('Avg. Order Value', money(dashboard.averageOrderValue)),
            _tableRow('Gross Margin', '${fmt(dashboard.grossMargin)}%'),
            _tableRow('Net Margin', '${fmt(dashboard.netMargin)}%'),
          ],
        ),
        pw.SizedBox(height: 20),

        // Cashflow
        pw.Text(
          'Cashflow',
          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 8),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400),
          children: [
            _tableRow('Cash Inflow', money(dashboard.cashInflow)),
            _tableRow('Cash Outflow', money(dashboard.cashOutflow)),
            _tableRow('Net Cashflow', money(dashboard.netCashflow)),
          ],
        ),
        pw.SizedBox(height: 20),

        // Inventory snapshot
        pw.Text(
          'Inventory Snapshot',
          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 8),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400),
          children: [
            _tableRow('Total Products', '${dashboard.inventoryTotalProducts}'),
            _tableRow(
              'Total Units',
              '${dashboard.inventoryTotalUnits.toInt()}',
            ),
            _tableRow('Retail Value', money(dashboard.inventoryRetailValue)),
          ],
        ),
        pw.SizedBox(height: 20),

        // Top products
        if (dashboard.topProducts.isNotEmpty) ...[
          pw.Text(
            'Top Products by Revenue',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey400),
            children: [
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: PdfColors.grey200),
                children: [
                  _cell('Product', bold: true),
                  _cell('Qty Sold', bold: true),
                  _cell('Revenue', bold: true),
                ],
              ),
              for (final p in dashboard.topProducts)
                pw.TableRow(
                  children: [
                    _cell(p.name),
                    _cell('${p.totalSold.toInt()}'),
                    _cell(money(p.totalRevenue)),
                  ],
                ),
            ],
          ),
          pw.SizedBox(height: 20),
        ],

        // Sales by category
        if (dashboard.salesByCategory.isNotEmpty) ...[
          pw.Text(
            'Sales by Category',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey400),
            children: [
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: PdfColors.grey200),
                children: [
                  _cell('Category', bold: true),
                  _cell('Revenue', bold: true),
                ],
              ),
              for (final c in dashboard.salesByCategory)
                pw.TableRow(children: [_cell(c.name), _cell(money(c.revenue))]),
            ],
          ),
          pw.SizedBox(height: 20),
        ],

        // Recent orders
        if (dashboard.recentSales.isNotEmpty) ...[
          pw.Text(
            'Recent Orders',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey400),
            children: [
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: PdfColors.grey200),
                children: [
                  _cell('Transaction', bold: true),
                  _cell('Date', bold: true),
                  _cell('Status', bold: true),
                  _cell('Total', bold: true),
                ],
              ),
              for (final s in dashboard.recentSales)
                pw.TableRow(
                  children: [
                    _cell(
                      s.id.length > 16 ? '${s.id.substring(0, 16)}...' : s.id,
                    ),
                    _cell(s.date),
                    _cell(s.paymentStatus),
                    _cell(money(s.total)),
                  ],
                ),
            ],
          ),
        ],
      ],
    ),
  );

  return doc;
}

pw.TableRow _tableRow(String label, String value) {
  return pw.TableRow(
    children: [
      pw.Padding(padding: const pw.EdgeInsets.all(8), child: pw.Text(label)),
      pw.Padding(
        padding: const pw.EdgeInsets.all(8),
        child: pw.Text(
          value,
          style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
          textAlign: pw.TextAlign.right,
        ),
      ),
    ],
  );
}

pw.Widget _cell(String text, {bool bold = false}) {
  return pw.Padding(
    padding: const pw.EdgeInsets.all(6),
    child: pw.Text(
      text,
      style: bold ? pw.TextStyle(fontWeight: pw.FontWeight.bold) : null,
    ),
  );
}
