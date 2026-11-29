import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:salepilot_desktop/core/app_prefs.dart';
import 'package:salepilot_desktop/core/receipt_printer.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';
import 'package:salepilot_desktop/features/pos/receipt_pdf.dart';

/// The counter's receipt printer is chosen once and then used silently. What
/// matters here is that the choice survives a restart, that a till which never
/// chose one still falls back to the OS dialog, and that the receipt is built
/// for the roll actually loaded — an 80mm layout on 58mm paper loses the price
/// column.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppPrefs> prefsWith([Map<String, Object> values = const {}]) async {
    SharedPreferences.setMockInitialValues(values);
    return AppPrefs(await SharedPreferences.getInstance());
  }

  group('printer selection', () {
    test('a till with no printer chosen falls back to the system dialog', () async {
      final printer = ReceiptPrinter(await prefsWith());
      expect(printer.hasPrinter, isFalse);
      expect(printer.resolvePrinter(), isNull);
    });

    test('the chosen printer survives a restart', () async {
      final prefs = await prefsWith();
      await prefs.setReceiptPrinter(url: 'win://XP-58', name: 'XP-58 Thermal');

      // A fresh AppPrefs over the same store is what the next launch sees.
      final reopened = ReceiptPrinter(AppPrefs(await SharedPreferences.getInstance()));
      expect(reopened.hasPrinter, isTrue);
      expect(reopened.printerName, 'XP-58 Thermal');
      expect(reopened.resolvePrinter()!.url, 'win://XP-58');
    });

    test('clearing the printer goes back to the system dialog', () async {
      final prefs = await prefsWith();
      await prefs.setReceiptPrinter(url: 'win://XP-58', name: 'XP-58 Thermal');
      await prefs.clearReceiptPrinter();

      final printer = ReceiptPrinter(prefs);
      expect(printer.hasPrinter, isFalse);
      expect(printer.resolvePrinter(), isNull);
    });

    test('a saved printer resolves without enumerating the system', () async {
      // Rebuilding from the saved url is what keeps a sale off the slow
      // Windows printer listing; the name is carried so settings can show it.
      final prefs = await prefsWith({
        'receipt_printer_url': 'win://Counter',
        'receipt_printer_name': 'Counter Printer',
      });
      final resolved = ReceiptPrinter(prefs).resolvePrinter();
      expect(resolved!.url, 'win://Counter');
      expect(resolved.name, 'Counter Printer');
    });
  });

  group('paper width', () {
    test('defaults to 80mm, the common counter roll', () async {
      final prefs = await prefsWith();
      expect(prefs.receiptPaperWidth, ReceiptPaperWidth.mm80);
    });

    test('a 58mm choice survives a restart', () async {
      final prefs = await prefsWith();
      await prefs.setReceiptPaperWidth(ReceiptPaperWidth.mm58);

      final reopened = AppPrefs(await SharedPreferences.getInstance());
      expect(reopened.receiptPaperWidth, ReceiptPaperWidth.mm58);
    });

    test('an unrecognised stored value falls back to 80mm', () async {
      final prefs = await prefsWith({'receipt_paper_width': 'mm999'});
      expect(prefs.receiptPaperWidth, ReceiptPaperWidth.mm80);
    });
  });

  group('receipt layout', () {
    final sale = Sale(
      transactionId: 'SALE-TEST-0001',
      timestamp: DateTime.now().toIso8601String(),
      cart: const [],
      total: 25,
      subtotal: 25,
      tax: 0,
      discount: 0,
      amountPaid: 25,
      paymentStatus: 'paid',
    );
    final settings = StoreSettings(storeName: 'Test Store');

    test('builds a narrower page for a 58mm roll than an 80mm one', () async {
      final narrow = await buildReceiptPdf(sale, settings,
          paperWidth: ReceiptPaperWidth.mm58);
      final wide = await buildReceiptPdf(sale, settings,
          paperWidth: ReceiptPaperWidth.mm80);

      // Both must produce a real document, and the narrow roll must not be
      // laid out at the wide roll's width.
      expect(narrow.document.pdfPageList.pages.single.pageFormat.width,
          lessThan(wide.document.pdfPageList.pages.single.pageFormat.width));
    });

    test('defaults to 80mm when no width is passed', () async {
      final fallback = await buildReceiptPdf(sale, settings);
      final wide = await buildReceiptPdf(sale, settings,
          paperWidth: ReceiptPaperWidth.mm80);

      expect(fallback.document.pdfPageList.pages.single.pageFormat.width,
          wide.document.pdfPageList.pages.single.pageFormat.width);
    });
  });
}
