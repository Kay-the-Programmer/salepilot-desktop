import 'dart:typed_data';

import '../data/models/open_tab.dart';
import '../data/models/store_settings.dart';
import '../shared/currency.dart';
import 'app_prefs.dart';
import 'escpos.dart';
import 'tax/tax_engine.dart';
import 'tax/tax_label.dart';

/// Renders an open bill as an ESC/POS byte stream.
///
/// A venue has TWO documents, not one. The table asks for the bill, reads it,
/// argues about it, and only then pays — at which point there is a receipt.
/// Printing the paid receipt at the asking stage would be a receipt for a
/// payment that has not happened.
///
/// So this is marked as not a receipt and carries no payment lines, no change,
/// no barcode and no drawer pulse. Mirrors the web till's
/// `utils/billEscPos.ts`: a bill printed from the desktop and one printed from
/// the web are the same document, and the two must be kept in step.
Uint8List buildBillEscPos(
  OpenTab tab,
  StoreSettings settings, {
  required ReceiptPaperWidth paperWidth,
}) {
  final columns = escPosColumns[paperWidth.millimetres] ?? 48;
  final b = EscPosBuilder(columns);
  String money(double n) => formatCurrency(n, settings);

  // Tax through the same engine the till, the web client and the server all
  // run, so the figure on the bill is the figure that will be charged. A bill
  // that disagrees with the till by a kwacha is a bill the venue stops
  // printing — and a venue selling both zero-rated food and standard-rated
  // drink has a mixed bill on every table, which one flat rate gets wrong.
  // A member's promised reward is taken off when the bill reaches the till, so
  // the paper has to show it or the table is asked for more than it pays.
  final percent = tab.offerDiscountPercent ?? 0;
  final gross = tab.items.fold<double>(0, (sum, i) => sum + i.lineTotal);
  final taxes = computeTax(
    [
      for (final item in tab.items)
        TaxLine(
          price: item.price,
          quantity: item.quantity,
          taxClass: toTaxClass(item.taxClass),
        ),
    ],
    percent > 0 ? gross * percent / 100 : 0,
    TaxConfig(
      standardRatePct: settings.taxRate,
      pricesIncludeTax: settings.pricesIncludeTax,
    ),
  );
  final net = taxes.subtotal;
  final tax = taxes.tax;
  final total = taxes.total;

  b.init();

  // ── Header ──
  b.align(EscPosAlign.center).bold(true).size(true);
  b.line('BILL');
  b.size(false);
  b.line(settings.storeName);
  b.bold(false);
  // Said plainly, in words a customer reads rather than infers from a missing
  // payment line.
  b.line('Not a receipt - not yet paid');
  final address = settings.address;
  if (address != null && address.isNotEmpty) {
    for (final l in wrapEscPos(address, columns)) {
      b.line(l);
    }
  }
  final phone = settings.phone;
  if (phone != null && phone.isNotEmpty) b.line(phone);
  b.align(EscPosAlign.left).feed(1).rule();

  // ── Which bill ──
  b.bold(true);
  b.line(tab.label);
  b.bold(false);
  b.columnsRow('Opened', _formatDateTime(tab.openedAt));
  final server = tab.openedByName;
  if (server != null && server.isNotEmpty) {
    b.columnsRow('Served by', _clip(server, columns - 11));
  }
  b.rule();

  // ── Items ──
  for (final item in tab.items) {
    for (final l in wrapEscPos(item.name, columns)) {
      b.line(l);
    }
    b.columnsRow('  ${_qty(item.quantity)} x ${money(item.price)}', money(item.lineTotal));
  }
  b.rule();

  // ── Money ──
  b.columnsRow('Subtotal', money(net));
  if (taxes.discount > 0) {
    b.columnsRow(tab.offerLabel ?? 'Discount', '-${money(taxes.discount)}');
  }
  if (tax > 0) {
    b.columnsRow(
      taxLineLabel(netOfGoods: net - taxes.discount, tax: tax, settings: settings),
      money(tax),
    );
  }

  b.bold(true).size(true);
  // Double width halves the usable columns, so the total is laid out against
  // that narrower grid or it wraps.
  b.text('${_row((columns / 2).floor(), 'TO PAY', money(total))}\n');
  b.feed(1).size(false).bold(false);

  // ── Footer ──
  b.align(EscPosAlign.center);
  b.line('Please pay at the till');
  b.align(EscPosAlign.left);
  // No drawer pulse: nothing has been taken, so the drawer has no business
  // opening.
  b.cut();

  return b.build();
}

String _row(int columns, String left, String right) {
  final room = (columns - right.length - 1).clamp(0, columns);
  final l = left.length > room ? left.substring(0, room) : left;
  final gap = (columns - l.length - right.length).clamp(0, columns);
  return '$l${' ' * gap}$right';
}

String _clip(String value, int max) =>
    max <= 0 || value.length <= max ? value : value.substring(0, max);

String _qty(double q) => q == q.roundToDouble() ? q.toStringAsFixed(0) : _trimNum(q);

String _trimNum(double n) => n.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

String _formatDateTime(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
}
