import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/core/app_prefs.dart';
import 'package:salepilot_desktop/core/escpos.dart';
import 'package:salepilot_desktop/core/escpos_transport.dart';
import 'package:salepilot_desktop/core/receipt_escpos.dart';
import 'package:salepilot_desktop/core/tax/refund.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';

/// These are the bytes a thermal printer actually receives. Getting them wrong
/// does not throw — it prints garbage, or nothing, on a customer's receipt — so
/// the control codes are pinned exactly.
///
/// The web till has the same suite over `utils/escpos.ts`. The two clients must
/// keep producing the same receipt for the same sale.
void main() {
  final settings = StoreSettings(
    storeName: 'Kay Mart',
    address: '12 Cairo Road, Lusaka',
    phone: '+260971234567',
    currencySymbol: 'K',
    currencyCode: 'ZMW',
    taxRate: 16,
    receiptFooter: 'Thank you for your purchase!',
  );

  Sale saleWith({List<CartItem>? cart}) => Sale(
        transactionId: 'SALE-1787044297768-i5f0wxz',
        timestamp: '2026-08-22T10:30:00.000Z',
        cart: cart ??
            [
              CartItem(
                productId: 'p1',
                name: 'Test Soda 500ml',
                sku: 'MM-1',
                price: 25,
                quantity: 2,
                stock: 10,
              ),
            ],
        subtotal: 50,
        tax: 8,
        discount: 0,
        total: 58,
        amountPaid: 58,
        paymentStatus: 'paid',
      );

  /// A sale carrying what the receipt used to leave off the paper: a split
  /// payment with a reference, and a basket taxed at more than one class.
  /// Mirrors the fixtures in `salepilot/utils/receiptEscPos.test.ts`.
  Sale fullSale() => Sale(
        transactionId: 'SALE-1787044297768-i5f0wxz',
        timestamp: '2026-08-22T10:30:00.000Z',
        cart: [
          CartItem(
            productId: 'bread',
            name: 'Bread',
            sku: 'BRD',
            price: 100,
            quantity: 1,
            stock: 5,
          ),
          CartItem(
            productId: 'maize',
            name: 'Mealie meal',
            sku: 'MZE',
            price: 50,
            quantity: 1,
            stock: 5,
            taxClass: 'zero',
          ),
        ],
        subtotal: 150,
        tax: 16,
        discount: 0,
        total: 166,
        amountPaid: 166,
        paymentStatus: 'paid',
        storeCreditUsed: 20,
        payments: [
          Payment(
            id: 'pay-1',
            method: 'MTN',
            amount: 120,
            date: '2026-08-22T10:30:00.000Z',
            reference: 'MP2208.1234.A567',
          ),
          Payment(
            id: 'pay-2',
            method: 'Cash',
            amount: 46,
            date: '2026-08-22T10:30:00.000Z',
          ),
        ],
        taxBreakdown: const [
          SaleTaxRow(taxClass: 'standard', ratePct: 16, net: 100, tax: 16),
          SaleTaxRow(taxClass: 'zero', ratePct: 0, net: 50, tax: 0),
        ],
      );

  /// The stream with control codes removed, leaving only what lands on paper.
  /// Measuring raw bytes would count command sequences as printed characters.
  List<String> printedLines(List<int> bytes) {
    const escLen = {0x40: 2, 0x74: 3, 0x61: 3, 0x45: 3, 0x70: 5};
    // GS h/w/H/f configure a barcode; GS k emits one, and is the single
    // command whose length rides in the stream rather than being fixed.
    // Skipping it by a guessed width spills its payload into the printed text.
    const gsLen = {0x21: 3, 0x56: 4, 0x68: 3, 0x77: 3, 0x48: 3, 0x66: 3};
    final out = <String>[];
    var line = '';
    var i = 0;
    while (i < bytes.length) {
      final b = bytes[i];
      if (b == 0x1b) {
        i += escLen[bytes[i + 1]] ?? 2;
        continue;
      }
      if (b == 0x1d) {
        i += bytes[i + 1] == 0x6b ? 4 + bytes[i + 3] : gsLen[bytes[i + 1]] ?? 3;
        continue;
      }
      if (b == 0x0a) {
        out.add(line);
        line = '';
        i += 1;
        continue;
      }
      line += String.fromCharCode(b);
      i += 1;
    }
    if (line.isNotEmpty) out.add(line);
    return out;
  }

  group('EscPosBuilder', () {
    test('starts with the reset the printer expects', () {
      final bytes = EscPosBuilder().init().build();
      // ESC @ = initialise, then ESC t 0 = code page PC437.
      expect(bytes.take(5), [0x1b, 0x40, 0x1b, 0x74, 0x00]);
    });

    test('emits the documented alignment codes', () {
      expect(EscPosBuilder().align(EscPosAlign.left).build(), [0x1b, 0x61, 0]);
      expect(EscPosBuilder().align(EscPosAlign.center).build(), [0x1b, 0x61, 1]);
      expect(EscPosBuilder().align(EscPosAlign.right).build(), [0x1b, 0x61, 2]);
    });

    test('feeds before cutting, so the blade misses the last lines', () {
      expect(EscPosBuilder().cut().build(),
          [0x0a, 0x0a, 0x0a, 0x0a, 0x1d, 0x56, 0x42, 0x00]);
    });

    test('pulses the cash drawer on pin 2', () {
      expect(EscPosBuilder().openDrawer().build(), [0x1b, 0x70, 0x00, 0x19, 0xfa]);
    });

    test('rules the full width of the roll', () {
      expect(EscPosBuilder(32).rule().build().length, 33); // + line feed
      expect(EscPosBuilder(48).rule().build().length, 49);
    });
  });

  group('columnsRow', () {
    String row(int columns, String l, String r) =>
        String.fromCharCodes(EscPosBuilder(columns).columnsRow(l, r).build())
            .replaceAll('\n', '');

    test('pushes the value hard against the right margin', () {
      final r = row(32, 'Subtotal', '25.00');
      expect(r.length, 32);
      expect(r.startsWith('Subtotal'), isTrue);
      expect(r.endsWith('25.00'), isTrue);
    });

    test('truncates an over-long label rather than pushing the value off', () {
      final r = row(32, 'A' * 60, '9.99');
      expect(r.length, lessThanOrEqualTo(32));
      expect(r.endsWith('9.99'), isTrue);
    });
  });

  group('encodeEscPos', () {
    String enc(String v) => String.fromCharCodes(encodeEscPos(v));

    test('passes printable ASCII straight through', () {
      expect(enc('Cola 500ml'), 'Cola 500ml');
    });

    test('transliterates punctuation that arrives from pasted text', () {
      expect(enc('Chief’s “Best” – 2'), 'Chief\'s "Best" - 2');
    });

    test('folds a non-breaking space to a real one', () {
      expect(enc('K1 200.00'), 'K1 200.00');
    });

    test('drops characters the printer has no glyph for', () {
      // Dropping beats printing a different character than the screen showed.
      expect(enc('Café 你好'), 'Caf ');
    });
  });

  group('wrapEscPos', () {
    test('breaks a long name onto the roll instead of truncating it', () {
      final lines = wrapEscPos('Premium Imported Italian Olive Oil Extra Virgin', 20);
      expect(lines.length, greaterThan(1));
      for (final l in lines) {
        expect(l.length, lessThanOrEqualTo(20));
      }
      expect(lines.join(' '), 'Premium Imported Italian Olive Oil Extra Virgin');
    });

    test('hard-splits a single word longer than the roll', () {
      for (final l in wrapEscPos('A' * 50, 20)) {
        expect(l.length, lessThanOrEqualTo(20));
      }
    });

    test('returns one empty line for empty input', () {
      expect(wrapEscPos('', 20), ['']);
    });
  });

  group('buildReceiptEscPos', () {
    final bytes = buildReceiptEscPos(saleWith(), settings,
        paperWidth: ReceiptPaperWidth.mm80, attendedBy: 'Docs Owner');
    final text = String.fromCharCodes(bytes);

    test('opens with the printer reset and ends by cutting', () {
      expect(bytes.take(2), [0x1b, 0x40]);
      expect(bytes.skip(bytes.length - 4), [0x1d, 0x56, 0x42, 0x00]);
    });

    test('prints the store identity and the sale details', () {
      expect(text, contains('Kay Mart'));
      expect(text, contains('12 Cairo Road, Lusaka'));
      // The receipt code is the tail of the transaction id. It used to be the
      // first eight characters, which named no particular sale: every sale the
      // backend makes for years running starts 'SALE-17'.
      expect(text, contains(receiptCode(saleWith().transactionId)));
      expect(text, contains('Docs Owner'));
      expect(text, contains('Test Soda 500ml'));
      expect(text, contains('TOTAL'));
    });

    test('does not pulse the drawer unless asked', () {
      expect(text.contains(String.fromCharCodes([0x1b, 0x70])), isFalse);
      final withDrawer = buildReceiptEscPos(saleWith(), settings,
          paperWidth: ReceiptPaperWidth.mm80, openDrawer: true);
      expect(
        String.fromCharCodes(withDrawer)
            .contains(String.fromCharCodes([0x1b, 0x70, 0x00, 0x19, 0xfa])),
        isTrue,
      );
    });

    test('prints whole units without a decimal tail', () {
      // "2 x K25.00", never "2.0 x K25.00".
      expect(text, contains('2 x K25.00'));
    });
  });

  group('paper width', () {
    test('never overflows the roll, whatever the content', () {
      final longName = saleWith(cart: [
        CartItem(
          productId: 'p',
          name: 'Premium Imported Italian Extra Virgin Olive Oil 1L',
          sku: 'X',
          price: 25,
          quantity: 2,
          stock: 5,
        ),
      ]);
      for (final line in printedLines(buildReceiptEscPos(longName, settings,
          paperWidth: ReceiptPaperWidth.mm58))) {
        expect(line.length, lessThanOrEqualTo(32));
      }
    });

    test('a narrow roll really is narrower', () {
      int longest(ReceiptPaperWidth w) => printedLines(
              buildReceiptEscPos(saleWith(), settings, paperWidth: w))
          .map((l) => l.length)
          .reduce((a, b) => a > b ? a : b);

      expect(longest(ReceiptPaperWidth.mm58), lessThanOrEqualTo(32));
      expect(longest(ReceiptPaperWidth.mm80), lessThanOrEqualTo(48));
      expect(longest(ReceiptPaperWidth.mm58),
          lessThan(longest(ReceiptPaperWidth.mm80)));
    });
  });

  /// Recognising the counter printer by model name is what saves the operator
  /// picking "POS-58" out of a list of office printers, and stops the single
  /// most consequential setting — roll width — being left wrong.
  group('printer recognition', () {
    test('spots the common thermal model names', () {
      for (final name in [
        'POS-58',
        'XP-80C',
        'EPSON TM-T20III Receipt',
        'Thermal Printer',
        'ZJ-5890K',
        'GP-80250I',
        'SRP-350',
        'RP80 Receipt Printer',
      ]) {
        expect(looksThermal(name), isTrue, reason: name);
      }
    });

    test('does not mistake an office printer for a till printer', () {
      for (final name in [
        'HP LaserJet Pro M404',
        'Microsoft Print to PDF',
        'Canon PIXMA G3010',
        'OneNote (Desktop)',
        'Fax',
      ]) {
        expect(looksThermal(name), isFalse, reason: name);
      }
    });

    test('reads the roll width out of the model name', () {
      expect(guessPaperWidth('POS-58'), 58);
      expect(guessPaperWidth('XP-80C'), 80);
      expect(guessPaperWidth('ZJ-5890K'), 58);
      // Says nothing about width — better to leave the default than guess.
      expect(guessPaperWidth('EPSON TM-T20III'), isNull);
    });
  });


  group('what the receipt was leaving off the paper', () {
    test('splits the tax by class when more than one applied', () {
      // A customer reclaiming tax, or an inspector reading the roll, has to
      // see which class applied — zero-rated and exempt are not the same
      // thing on a tax return even though both cost nothing.
      final text = printedLines(
        buildReceiptEscPos(fullSale(), settings,
            paperWidth: ReceiptPaperWidth.mm80),
      ).join(String.fromCharCode(10));
      expect(text, contains('Standard 16% (100.00)'));
      expect(text, contains('Zero rated (50.00)'));
    });

    test('does not split a basket that was all at one rate', () {
      // Already fully described by the tax line above it.
      final text = printedLines(
        buildReceiptEscPos(saleWith(), settings,
            paperWidth: ReceiptPaperWidth.mm80),
      ).join(String.fromCharCode(10));
      expect(text, isNot(contains('Standard')));
    });

    test('prints the reference under the payment it belongs to', () {
      // What a customer quotes when querying a mobile-money payment. Web
      // printed it; this till did not.
      final lines = printedLines(buildReceiptEscPos(fullSale(), settings,
          paperWidth: ReceiptPaperWidth.mm80));
      final mtn = lines.indexWhere((l) => l.contains('MTN'));
      expect(mtn, greaterThanOrEqualTo(0));
      expect(lines[mtn + 1], contains('Ref: MP2208.1234.A567'));
    });

    test('adds no Ref line to a payment that has none', () {
      final text = printedLines(
        buildReceiptEscPos(fullSale(), settings,
            paperWidth: ReceiptPaperWidth.mm80),
      ).join(String.fromCharCode(10));
      expect(text.split('Ref:').length - 1, 1);
    });

    test('still shows store credit and every tender', () {
      final text = printedLines(
        buildReceiptEscPos(fullSale(), settings,
            paperWidth: ReceiptPaperWidth.mm80),
      ).join(String.fromCharCode(10));
      expect(text, contains('Store credit'));
      expect(text, contains('MTN'));
      expect(text, contains('Cash'));
    });
  });

  group('how a tax class reads', () {
    test('names zero-rated and exempt apart', () {
      expect(
        receiptClassLabel(
          const SaleTaxRow(taxClass: 'zero', ratePct: 0, net: 50),
        ),
        'Zero rated (50.00)',
      );
      expect(
        receiptClassLabel(
          const SaleTaxRow(taxClass: 'exempt', ratePct: 0, net: 30),
        ),
        'Exempt (30.00)',
      );
    });

    test('names the standard rate, trimmed', () {
      expect(
        receiptClassLabel(
          const SaleTaxRow(taxClass: 'standard', ratePct: 16, net: 100),
        ),
        'Standard 16% (100.00)',
      );
    });
  });

  _barcodeTests();
}

/// A barcode is the one thing on a receipt whose correctness nobody can eyeball:
/// a wrong byte prints bars that look perfectly convincing and scan as nothing,
/// or as the wrong sale. Mirrors the web till's suite over utils/escpos.ts —
/// the two clients must keep printing the same receipt for the same sale.
void _barcodeTests() {
  group('barcode', () {
    List<int> bytesFor(String value) =>
        EscPosBuilder().barcode(value).build().toList();

    test('sets the geometry before emitting the symbol', () {
      // GS h 64 (height), GS w 2 (module width), GS H 2 (number below the
      // bars), GS f 0 (that number in Font A).
      expect(bytesFor('AB').take(12), [
        0x1d, 0x68, 64, //
        0x1d, 0x77, 2, //
        0x1d, 0x48, 2, //
        0x1d, 0x66, 0,
      ]);
    });

    test('emits CODE128 in the length-prefixed form, code set B', () {
      // GS k 73 n, then '{' 'B' 'A' 'B'. n counts the selector.
      expect(bytesFor('AB').skip(12), [0x1d, 0x6b, 73, 4, 0x7b, 0x42, 0x41, 0x42]);
    });

    test('counts the code-set selector in the length byte', () {
      final b = bytesFor('SALEPILOT1');
      // Without this the printer reads past the end of the data and prints a
      // symbol that scans as the wrong thing, or not at all.
      expect(b[15], 'SALEPILOT1'.length + 2);
      expect(b.length, 12 + 4 + b[15]);
    });

    test('doubles a literal brace, which would otherwise switch code set', () {
      expect(bytesFor('A{B').skip(18), [0x41, 0x7b, 0x7b, 0x42]);
    });

    test('drops characters code set B cannot carry, rather than voiding the symbol', () {
      expect(bytesFor('ABéC').skip(18), [0x41, 0x42, 0x43]);
    });

    test('emits nothing at all when there is nothing to encode', () {
      // Better a receipt with no barcode than one carrying an empty symbol.
      expect(bytesFor(''), isEmpty);
      expect(bytesFor('éè'), isEmpty);
    });
  });

  group('receiptCode', () {
    test('tells apart two sales made in the same second', () {
      expect(receiptCode('SALE-1787044297768-i5f0wxz'),
          isNot(receiptCode('SALE-1787044297768-q9c2mtv')));
    });

    test('is still a piece of the transaction id, so the sale can be found by it', () {
      // Sales are searched by case-insensitive substring. A code prettied up by
      // stripping the separators would scan into the search box and match
      // nothing at all.
      const id = '3f2a1b9c-4d5e-6f70-8a9b-cdef01234567';
      expect(id.toLowerCase(), contains(receiptCode(id).toLowerCase()));
    });

    test('agrees with the web till, character for character', () {
      // Same sale, same code, whichever till printed the paper.
      expect(receiptCode('SALE-1787044297768-i5f0wxz'), '68-I5F0WXZ');
      expect(receiptCode('3f2a1b9c-4d5e-6f70-8a9b-cdef01234567'), 'EF01234567');
    });

    test('uses a short id whole rather than padding or truncating it', () {
      expect(receiptCode('AB12'), 'AB12');
    });

    test('survives a blank id', () {
      // A receipt still has to print. A blank code drops the barcode; it must
      // not throw and lose the sale's receipt entirely.
      expect(receiptCode(''), '');
    });
  });
}
