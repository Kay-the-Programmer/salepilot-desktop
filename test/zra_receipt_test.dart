import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/core/app_prefs.dart';
import 'package:salepilot_desktop/core/receipt_escpos.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';
import 'package:salepilot_desktop/data/services/zra_receipt.dart';

void main() {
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
  String text(ZraReceipt? f, [ReceiptPaperWidth w = ReceiptPaperWidth.mm80]) =>
      String.fromCharCodes(buildReceiptEscPos(sale, settings, paperWidth: w, fiscal: f));

  test('prints rcptNo, SDC id, signature and a QR once filed', () {
    final out = text(ZraReceipt.fromJson({
      'status': 'filed', 'rcptNo': 1234, 'sdcId': 'SDC0012345', 'rcptSign': 'SIGN5678',
      'intrlData': 'ABCD1234', 'qrCodeUrl': 'https://zra.example/v?i=1234',
    }));
    expect(out, contains('ZRA SMART INVOICE'));
    expect(out, contains('1234'));
    expect(out, contains('SDC0012345'));
    expect(out, contains('SIGN5678'));
    expect(out, contains('\x1d(k'));
  });

  test('says pending, and invents no number, before the VSDC answers', () {
    final out = text(const ZraReceipt(status: 'pending'), ReceiptPaperWidth.mm58);
    expect(out, contains('pending'));
    expect(RegExp(r'Invoice No\s+\d').hasMatch(out), isFalse);
  });

  test('a filing with rcptNo 0 is not treated as filed', () {
    expect(ZraReceipt.fromJson({'status': 'filed', 'rcptNo': 0}).isFiled, isFalse);
  });

  test('prints the shop TPIN when it has one', () {
    final out = String.fromCharCodes(buildReceiptEscPos(
      sale,
      StoreSettings.fromJson({'name': 'Test Store', 'tpin': '1001234567'}),
      paperWidth: ReceiptPaperWidth.mm80,
    ));
    expect(out, contains('1001234567'));
    expect(text(null), isNot(contains('TPIN')));
  });

  test('no ZRA section for a shop that does not file', () {
    expect(text(null), isNot(contains('ZRA')));
  });
}
