import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../data/models/sale.dart';
import '../data/models/store_settings.dart';
import '../data/services/zra_receipt.dart';
import '../features/pos/receipt_pdf.dart';
import 'app_prefs.dart';
import 'escpos_transport.dart';
import 'logger.dart';
import 'receipt_escpos.dart';

export 'escpos_transport.dart'
    show PrintFailure, PrinterConnection, UsbPrinterInfo, openableUsbPrinters;

/// Sends receipts to the counter's thermal printer.
///
/// Three ways to reach one, because no single one covers the hardware shops
/// actually buy:
///
///  * [PrinterConnection.rawWindows] — ESC/POS bytes straight to a printer
///    Windows knows about. The default for a thermal printer: fast, and the
///    only path that can cut the paper or kick the cash drawer.
///  * [PrinterConnection.serial] — ESC/POS to a COM port. The path for a
///    pocket or mobile printer: pairing one over Bluetooth gives Windows an
///    outgoing serial port and nothing else, so it never appears in the
///    printer list for the path above.
///  * [PrinterConnection.network] — ESC/POS over TCP to a printer with its own
///    IP, which is how one printer is shared between several tills.
///  * [PrinterConnection.driver] — render a page and hand it to the driver.
///    Slow and cannot cut, but correct for a genuine page printer, and the
///    behaviour every existing till has today.
///
/// The choice is per-machine, like the receipt mode: the printer is physically
/// attached to THIS counter, not to the store.
class ReceiptPrinter {
  ReceiptPrinter(this._prefs, {this.zraLookup});

  /// Fetches a sale's ZRA Smart Invoice details (rcptNo, signature, QR) so the
  /// receipt is compliant. Null in tests and where no API is wired.
  final Future<ZraReceipt?> Function(String saleId)? zraLookup;

  final AppPrefs _prefs;

  /// Every printer Windows can see.
  ///
  /// Note this only lists printers the OS has installed. A printer plugged in
  /// with no driver at all will not appear — Windows has to know the device
  /// before anything can address it, including the raw path.
  Future<List<Printer>> available() async {
    try {
      return await Printing.listPrinters();
    } catch (e, st) {
      log.w('Could not list printers', error: e, stackTrace: st);
      return const [];
    }
  }

  /// Printers whose model name marks them as thermal, so settings can lead with
  /// the one that is almost certainly the counter printer.
  Future<List<Printer>> availableThermal() async =>
      (await available()).where((p) => looksThermal(p.name)).toList();

  PrinterConnection get connection =>
      PrinterConnection.fromName(_prefs.printerConnectionName);

  bool get hasPrinter => switch (connection) {
        PrinterConnection.network => (_prefs.printerHost ?? '').isNotEmpty,
        PrinterConnection.serial => (_prefs.printerSerialPort ?? '').isNotEmpty,
        PrinterConnection.usbPrinter =>
          (_prefs.printerUsbDevicePath ?? '').isNotEmpty,
        _ => (_prefs.receiptPrinterUrl ?? '').isNotEmpty,
      };

  /// Find a plugged-in USB printer and set the till up to use it.
  ///
  /// This is what makes a micro-printer plug and play. Windows binds these the
  /// moment they are plugged in but creates no print queue, so they appear
  /// nowhere a shopkeeper would think to look, and every other transport needs
  /// something the shopkeeper has to know: a queue name, a COM port, an IP
  /// address. The device is addressable regardless, so the till can simply find
  /// it and get on with printing.
  ///
  /// Runs once — see [AppPrefs.usbAutoDetected] — and never overrides a printer
  /// that is already set up. A shop that deliberately chose the network printer
  /// keeps it.
  ///
  /// Returns the printer it adopted, or null if it changed nothing.
  Future<UsbPrinterInfo?> autoDetectUsbPrinter() async {
    if (_prefs.usbAutoDetected) return null;
    // Whatever is already configured was chosen on purpose; leave it be.
    if (hasPrinter) {
      await _prefs.setUsbAutoDetected(true);
      return null;
    }

    final found = openableUsbPrinters();
    // Only when there is exactly one. Two printers attached is a real choice
    // about which one receipts come out of, and guessing it silently is worse
    // than asking — settings lists them both.
    if (found.length != 1) {
      if (found.isEmpty) await _prefs.setUsbAutoDetected(true);
      return null;
    }

    final printer = found.single;
    await _prefs.setPrinterUsbDevicePath(printer.devicePath);
    await _prefs.setPrinterConnectionName(PrinterConnection.usbPrinter.name);
    await _prefs.setUsbAutoDetected(true);
    log.i('Adopted USB printer ${printer.label} at ${printer.devicePath}');
    return printer;
  }

  /// The chosen Windows printer's name, or null when none is chosen. This is
  /// the device itself, independent of how it is reached — see [printerLabel]
  /// for what to show the user.
  String? get printerName => _prefs.receiptPrinterName;

  /// What the till is pointed at, for display and for error messages.
  String get printerLabel => switch (connection) {
        PrinterConnection.network =>
          '${_prefs.printerHost ?? 'network printer'}:${_prefs.printerPort}',
        PrinterConnection.serial => _prefs.printerSerialPort ?? 'COM port',
        PrinterConnection.usbPrinter => _usbLabel(),
        _ => _prefs.receiptPrinterName ?? 'system dialog',
      };

  /// Name the saved USB printer without re-enumerating on every receipt.
  String _usbLabel() {
    final path = _prefs.printerUsbDevicePath;
    if (path == null || path.isEmpty) return 'USB printer';
    final match = RegExp(r'VID_([0-9A-Fa-f]{4})&PID_([0-9A-Fa-f]{4})')
        .firstMatch(path);
    if (match == null) return 'USB printer';
    return 'USB printer (${match.group(1)!.toUpperCase()}:'
        '${match.group(2)!.toUpperCase()})';
  }

  ReceiptPaperWidth get paperWidth => _prefs.receiptPaperWidth;

  bool get openDrawer => _prefs.openDrawerOnPrint;

  /// The saved printer as something [Printing] can print to, or null.
  ///
  /// Rebuilt from the saved url rather than matched against a fresh listing:
  /// enumerating printers is slow on Windows, and a sale should not wait on it.
  Printer? resolvePrinter() {
    final url = _prefs.receiptPrinterUrl;
    if (url == null || url.isEmpty) return null;
    return Printer(url: url, name: _prefs.receiptPrinterName ?? url);
  }

  /// Print a completed sale.
  ///
  /// Throws [PrintFailure] if the printer refuses, so the caller can offer the
  /// receipt on screen instead. The sale is already banked by this point; a
  /// jammed printer must never be allowed to look like a failed sale.
  Future<void> printReceipt(
    Sale sale,
    StoreSettings settings, {
    String? attendedBy,
  }) async {
    final lookup = zraLookup;
    final fiscal = lookup == null ? null : await lookup(sale.transactionId);
    if (connection == PrinterConnection.driver) {
      // No ESC/POS on this path — a rendered page carries no commands, so it
      // can neither cut nor open the drawer.
      final doc = await buildReceiptPdf(
        sale,
        settings,
        attendedBy: attendedBy,
        paperWidth: paperWidth,
        fiscal: fiscal,
      );
      return printDocument(doc);
    }

    await printBytes(buildReceiptEscPos(
      sale,
      settings,
      paperWidth: paperWidth,
      attendedBy: attendedBy,
      openDrawer: openDrawer,
      fiscal: fiscal,
    ));
  }

  /// Send a raw ESC/POS stream over whichever transport this till is set to.
  Future<void> printBytes(Uint8List bytes) async {
    switch (connection) {
      case PrinterConnection.network:
        final host = _prefs.printerHost;
        if (host == null || host.isEmpty) {
          throw const PrintFailure('No printer address set. Add one in Receipt printer settings.');
        }
        return printNetwork(host, _prefs.printerPort, bytes);

      case PrinterConnection.serial:
        final port = _prefs.printerSerialPort;
        if (port == null || port.isEmpty) {
          throw const PrintFailure('No COM port chosen. Pick one in Receipt printer settings.');
        }
        return printSerial(port, bytes, baudRate: _prefs.printerBaudRate);

      case PrinterConnection.usbPrinter:
        final devicePath = _prefs.printerUsbDevicePath;
        if (devicePath == null || devicePath.isEmpty) {
          throw const PrintFailure('No USB printer chosen. Pick one in Receipt printer settings.');
        }
        return printUsbPrinter(devicePath, bytes);

      case PrinterConnection.rawWindows:
        final name = _prefs.receiptPrinterName;
        if (name == null || name.isEmpty) {
          throw const PrintFailure('No printer chosen. Pick one in Receipt printer settings.');
        }
        return printRawWindows(name, bytes);

      case PrinterConnection.driver:
        throw const PrintFailure('This printer is set to use the Windows driver, which cannot take raw receipts.');
    }
  }

  /// Print [doc] through the Windows driver. Goes straight to the chosen
  /// printer when there is one, and falls back to the OS dialog when there is
  /// not — a till that never picked a printer keeps working as it did before.
  Future<void> printDocument(pw.Document doc, {String jobName = 'Receipt'}) async {
    final printer = resolvePrinter();
    Future<Uint8List> render(PdfPageFormat _) async => doc.save();

    try {
      if (printer == null) {
        await Printing.layoutPdf(onLayout: render, name: jobName);
        return;
      }
      final ok = await Printing.directPrintPdf(
        printer: printer,
        onLayout: render,
        name: jobName,
      );
      if (!ok) {
        throw PrintFailure('${printer.name} did not accept the receipt.');
      }
    } on PrintFailure {
      rethrow;
    } catch (e, st) {
      log.w('Receipt print failed', error: e, stackTrace: st);
      throw PrintFailure(
        printer == null
            ? 'Could not print the receipt.'
            : 'Could not reach ${printer.name}. Check that it is on and has paper.',
      );
    }
  }

  /// Print an alignment sheet, so a printer can be proved from settings rather
  /// than discovered to be wrong during a customer's sale.
  Future<void> printTestPage() async {
    if (connection == PrinterConnection.driver) {
      return printDocument(
        await buildTestPdf(paperWidth, printerLabel),
        jobName: 'SalePilot printer test',
      );
    }
    await printBytes(buildTestEscPos(paperWidth, printerLabel));
  }
}
