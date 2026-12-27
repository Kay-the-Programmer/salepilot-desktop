import 'dart:typed_data';

import '../data/models/sale.dart';
import '../data/models/store_settings.dart';
import '../data/services/zra_receipt.dart';
import '../shared/currency.dart';
import 'app_prefs.dart';
import 'escpos.dart';
import 'tax/refund.dart';
import 'tax/tax_label.dart';

/// Renders a sale as an ESC/POS byte stream for a thermal printer.
///
/// Mirrors the web till's `utils/receiptEscPos.ts` — same information, same
/// order, so a receipt printed from the desktop and one printed from the web
/// are the same document. Keep the two in step.
Uint8List buildReceiptEscPos(
  Sale sale,
  StoreSettings settings, {
  required ReceiptPaperWidth paperWidth,
  String? attendedBy,
  bool openDrawer = false,
  ZraReceipt? fiscal,
}) {
  final columns = escPosColumns[paperWidth.millimetres] ?? 48;
  final b = EscPosBuilder(columns);
  String money(double n) => formatCurrency(n, settings);

  b.init();

  // ── Header ──
  b.align(EscPosAlign.center).bold(true).size(true);
  // Double width halves the columns.
  for (final l in wrapEscPos(settings.storeName, columns ~/ 2)) {
    b.line(l);
  }
  b.size(false).bold(false);
  final address = settings.address;
  if (address != null && address.isNotEmpty) {
    for (final l in wrapEscPos(address, columns)) {
      b.line(l);
    }
  }
  final phone = settings.phone;
  if (phone != null && phone.isNotEmpty) b.line(phone);
  final tpin = settings.tpin;
  if (tpin != null && tpin.isNotEmpty) b.line('TPIN: $tpin');
  b.align(EscPosAlign.left).feed(1).rule();

  // ── Sale identity ──
  final code = receiptCode(sale.transactionId);
  b.columnsRow('Receipt', code);
  b.columnsRow('Date', _formatDateTime(sale.timestamp));
  final customer = sale.customerName;
  if (customer != null && customer.isNotEmpty) {
    b.columnsRow('Customer', _clip(customer, columns - 10));
  }
  if (attendedBy != null && attendedBy.isNotEmpty) {
    b.columnsRow('Attended by', _clip(attendedBy, columns - 13));
  }
  b.rule();

  // ── Items ──
  // Name on its own line, then qty x price and the line total — a single row
  // cannot hold all four on a 58mm roll without truncating the name.
  for (final item in sale.cart) {
    for (final l in wrapEscPos(item.name, columns)) {
      b.line(l);
    }
    // Packs: "3 × Carton (24) + 5 = 77 units", as the web receipt says it.
    final quantity = item.soldAs != null
        ? '${item.soldAs} = ${_qty(item.quantity)} units'
        : '${_qty(item.quantity)} x ${money(item.price)}';
    final amount = money(item.lineTotal);
    if (quantity.length + amount.length + 3 <= columns) {
      b.columnsRow('  $quantity', amount);
    } else {
      // Packs are wordy. On a narrow roll the units were cut off the end.
      for (final l in wrapEscPos(quantity, columns - 2)) {
        b.line('  $l');
      }
      b.columnsRow('', amount);
    }
  }
  b.rule();

  // ── Money ──
  b.columnsRow('Subtotal', money(sale.subtotal));
  if (sale.discount > 0) b.columnsRow('Discount', '-${money(sale.discount)}');
  if (sale.storeCreditUsed > 0) {
    b.columnsRow('Store credit', '-${money(sale.storeCreditUsed)}');
  }
  if (sale.tax > 0) {
    b.columnsRow(
      taxLineLabel(
        netOfGoods: sale.subtotal - sale.discount,
        tax: sale.tax,
        settings: settings,
      ),
      money(sale.tax),
    );
    // Split by class when the sale carries one and more than one class was
    // involved. A single-class basket is already fully described by the line
    // above, and repeating it adds a line to the roll for nothing.
    final breakdown = sale.taxBreakdown ?? const <SaleTaxRow>[];
    if (breakdown.length > 1) {
      for (final row in breakdown) {
        b.columnsRow('  ${receiptClassLabel(row)}', money(row.tax));
      }
    }
  }

  // Double-width halves the usable columns, so the total is laid out against
  // that narrower grid or it wraps.
  b.bold(true).size(true);
  b.line(_row(columns ~/ 2, 'TOTAL', money(sale.total)));
  b.size(false).bold(false);

  for (final payment in sale.payments) {
    b.columnsRow(payment.method, money(payment.amount));
    // The mobile-money or card reference, which is what a customer quotes when
    // querying a payment. Web prints it; this did not.
    final reference = payment.reference;
    if (reference != null && reference.trim().isNotEmpty) {
      b.line('  Ref: ${reference.trim()}');
    }
  }
  final cash = sale.cashReceived;
  if (cash != null && cash > 0) {
    b.columnsRow('Cash', money(cash));
    b.columnsRow('Change', money(sale.changeDue ?? 0));
  }

  // ── ZRA Smart Invoice ── (same block as the web receipt)
  // ZRA requires the rcptNo ON the receipt; it exists only once the VSDC has
  // answered, so an earlier print says it is pending and a reprint carries it.
  if (fiscal != null) {
    b.rule().align(EscPosAlign.center).bold(true).line('ZRA SMART INVOICE').bold(false).align(EscPosAlign.left);
    if (fiscal.isFiled) {
      if (fiscal.sdcId != null) b.columnsRow('SDC ID', fiscal.sdcId!);
      b.columnsRow('Invoice No', fiscal.rcptNo!);
      if (fiscal.mrcNo != null) b.columnsRow('MRC', fiscal.mrcNo!);
      if (fiscal.vsdcDate != null) b.columnsRow('Date', fiscal.vsdcDate!);
      if (fiscal.intrlData != null) {
        b.line('Internal data:');
        for (final l in wrapEscPos(fiscal.intrlData!, columns)) {
          b.line(l);
        }
      }
      if (fiscal.rcptSign != null) {
        b.line('Signature:');
        for (final l in wrapEscPos(fiscal.rcptSign!, columns)) {
          b.line(l);
        }
      }
      if (fiscal.qrCodeUrl != null) {
        b.align(EscPosAlign.center).qr(fiscal.qrCodeUrl!).align(EscPosAlign.left);
      }
    } else {
      for (final l in wrapEscPos('Invoice No pending with ZRA. Ask for a reprint to receive it.', columns)) {
        b.line(l);
      }
    }
  }

  // ── Footer ──
  b.feed(1).align(EscPosAlign.center);
  final footer = settings.receiptFooter;
  if (footer != null && footer.isNotEmpty) {
    for (final l in wrapEscPos(footer, columns)) {
      b.line(l);
    }
  }
  // The receipt's own identity, scannable. A customer bringing this back for a
  // return or a query is found by passing the paper under the scanner instead
  // of reading ten characters off a thermal print.
  b.feed(1).barcode(code);
  b.align(EscPosAlign.left);

  if (openDrawer) b.openDrawer();
  b.cut();

  return b.build();
}

/// A short alignment sheet, so a printer can be proved from settings instead of
/// discovered to be wrong mid-sale.
Uint8List buildTestEscPos(ReceiptPaperWidth paperWidth, String printerLabel) {
  final columns = escPosColumns[paperWidth.millimetres] ?? 48;
  final b = EscPosBuilder(columns);
  b.init();
  b.align(EscPosAlign.center).bold(true).size(true).line('SalePilot');
  b.size(false).line('Printer test').bold(false).align(EscPosAlign.left);
  b.feed(1);
  b.columnsRow('Printer', _clip(printerLabel, columns - 9));
  b.columnsRow('Paper', paperWidth.label);
  b.columnsRow('Columns', '$columns');
  b.feed(1).rule();
  b.columnsRow('Left', 'Right');
  b.rule('=');
  b.feed(1);
  b.line('If the lines above reach both edges');
  b.line('without wrapping, this printer is');
  b.line('ready to use.');
  // Proves the printer can draw a barcode at all. Not every cheap clone
  // implements the command, and finding that out here beats finding it out from
  // a customer holding a receipt nobody can scan.
  b.feed(1).align(EscPosAlign.center).barcode('SALEPILOT1').align(EscPosAlign.left);
  b.cut();
  return b.build();
}

/// Characters of the transaction id that become the sale's receipt code.
const int _receiptCodeLength = 10;

/// The short code that identifies one sale, on paper and on screen.
///
/// Taken from the END of the transaction id, because that is where every id
/// this system mints carries its entropy: the backend produces
/// `SALE-<timestamp>-<random>` and this till produces a UUID. The head does not
/// distinguish anything — every web sale for years running begins `SALE-169`,
/// so a code cut from the front names no particular sale.
///
/// Kept as a literal tail of the id rather than something cleaner-looking with
/// the separators stripped: sales are searched by substring, so a code that is
/// still a piece of the id is one a scanner can find the sale with.
///
/// Mirrors `receiptCode` in the web till's `utils/receiptEscPos.ts`. The two
/// must agree, or one sale ends up with two different identifiers.
String receiptCode(String transactionId) {
  final id = transactionId.trim();
  final tail = id.length > _receiptCodeLength
      ? id.substring(id.length - _receiptCodeLength)
      : id;
  // Upper case reads far better in a thermal printer's small font, and the
  // sale lookup is case-insensitive, so nothing is lost by it.
  return tail.toUpperCase();
}

String _row(int columns, String left, String right) {
  final room = (columns - right.length - 1).clamp(0, columns);
  final l = left.length > room ? left.substring(0, room) : left;
  final gap = (columns - l.length - right.length).clamp(0, columns);
  return '$l${' ' * gap}$right';
}

String _clip(String value, int max) =>
    max <= 0 || value.length <= max ? value : value.substring(0, max);

/// Weighed goods sell in fractions; whole units should not print as "2.0".
String _qty(double q) => q == q.roundToDouble() ? q.toStringAsFixed(0) : _trimNum(q);

String _trimNum(double n) =>
    n.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

String _formatDateTime(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}

/// How one tax class reads on a receipt: what it is, and what it was taxed at.
///
/// Zero-rated and exempt are named separately even though both cost nothing.
/// A customer reclaiming tax, or an inspector reading the roll, needs to see
/// which of the two applied — they are not the same thing on a tax return.
/// Mirrors `classLabel` in `salepilot/utils/receiptEscPos.ts`.
String receiptClassLabel(SaleTaxRow row) {
  final net = row.net.toStringAsFixed(2);
  switch (row.taxClass) {
    case 'zero':
      return 'Zero rated ($net)';
    case 'exempt':
      return 'Exempt ($net)';
    default:
      final rate = row.ratePct == row.ratePct.roundToDouble()
          ? row.ratePct.toStringAsFixed(0)
          : row.ratePct.toStringAsFixed(2);
      return 'Standard $rate% ($net)';
  }
}
