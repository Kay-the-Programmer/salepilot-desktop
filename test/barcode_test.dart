import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/data/models/product.dart';
import 'package:salepilot_desktop/features/pos/barcode_matching.dart';
import 'package:salepilot_desktop/features/pos/widgets/barcode_listener.dart';

Product _p(String id, {String? barcode, String sku = '', String status = 'active'}) =>
    Product(
      id: id,
      name: 'P$id',
      sku: sku.isEmpty ? 'SKU-$id' : sku,
      price: 10,
      stock: 5,
      status: status,
      barcode: barcode,
    );

void main() {
  group('findProductForCode', () {
    test('exact barcode and SKU matches win, inactive products are skipped', () {
      final products = [
        _p('1', barcode: 'ABC123', status: 'archived'),
        _p('2', barcode: 'ABC123'),
        _p('3', sku: 'MYSKU'),
      ];
      expect(findProductForCode('ABC123', products)?.id, '2');
      expect(findProductForCode('MYSKU', products)?.id, '3');
      expect(findProductForCode('NOPE', products), isNull);
    });

    test('case-insensitive fallback for lettered codes', () {
      final products = [_p('1', barcode: 'abc-123'), _p('2', sku: 'Widget-9')];
      expect(findProductForCode('ABC-123', products)?.id, '1');
      expect(findProductForCode('widget-9', products)?.id, '2');
    });

    test('UPC-A ↔ EAN-13 leading-zero tolerance, both directions', () {
      // Stored 12-digit UPC-A, scanner sends 13-digit EAN with leading 0.
      final upc = [_p('1', barcode: '036000291452')];
      expect(findProductForCode('0036000291452', upc)?.id, '1');
      // Stored with leading zero, scanner sends stripped code.
      final ean = [_p('2', barcode: '0036000291452')];
      expect(findProductForCode('36000291452', ean)?.id, '2');
    });

    test('short numeric codes never cross-match on zero-stripping', () {
      final products = [_p('1', barcode: '01234')];
      expect(findProductForCode('1234', products), isNull);
    });
  });

  group('BarcodeListener', () {
    late DateTime fakeNow;
    DateTime clock() => fakeNow;

    Future<void> sendChars(WidgetTester tester, String chars,
        {required int gapMs}) async {
      for (final c in chars.split('')) {
        fakeNow = fakeNow.add(Duration(milliseconds: gapMs));
        await tester.sendKeyEvent(
            LogicalKeyboardKey(c.codeUnitAt(0)), character: c);
      }
    }

    Widget host({
      required ValueChanged<String> onScan,
      FocusNode? captureNode,
      TextEditingController? controller,
    }) {
      return MaterialApp(
        home: Scaffold(
          body: BarcodeListener(
            onScan: onScan,
            clock: clock,
            captureFocusNodes: [?captureNode],
            child: captureNode == null
                ? const SizedBox.expand()
                : TextField(focusNode: captureNode, controller: controller),
          ),
        ),
      );
    }

    testWidgets('fast burst + Enter fires a scan', (tester) async {
      fakeNow = DateTime(2026, 7, 19, 12);
      final scans = <String>[];
      await tester.pumpWidget(host(onScan: scans.add));

      await sendChars(tester, '12345678', gapMs: 10);
      fakeNow = fakeNow.add(const Duration(milliseconds: 10));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(scans, ['12345678']);
    });

    testWidgets('Tab suffix also terminates a scan', (tester) async {
      fakeNow = DateTime(2026, 7, 19, 12);
      final scans = <String>[];
      await tester.pumpWidget(host(onScan: scans.add));

      await sendChars(tester, '9876543', gapMs: 10);
      fakeNow = fakeNow.add(const Duration(milliseconds: 10));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      expect(scans, ['9876543']);
    });

    testWidgets('human-speed typing + Enter does not fire', (tester) async {
      fakeNow = DateTime(2026, 7, 19, 12);
      final scans = <String>[];
      await tester.pumpWidget(host(onScan: scans.add));

      await sendChars(tester, '1234', gapMs: 200); // resets between keys
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(scans, isEmpty);
    });

    testWidgets('suffix-less scanner: burst auto-commits after quiet period',
        (tester) async {
      fakeNow = DateTime(2026, 7, 19, 12);
      final scans = <String>[];
      await tester.pumpWidget(host(onScan: scans.add));

      await sendChars(tester, '5550001112', gapMs: 10);
      await tester.pump(const Duration(milliseconds: 150)); // flush timer
      expect(scans, ['5550001112']);
    });

    testWidgets('long slow-Bluetooth burst still qualifies via per-char speed',
        (tester) async {
      fakeNow = DateTime(2026, 7, 19, 12);
      final scans = <String>[];
      await tester.pumpWidget(host(onScan: scans.add));

      // 20 chars at 35ms/char = 665ms total: over maxBurstDuration (500ms)
      // but clearly scanner-speed per key.
      await sendChars(tester, 'abcdefghij0123456789', gapMs: 35);
      fakeNow = fakeNow.add(const Duration(milliseconds: 10));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(scans, ['abcdefghij0123456789']);
    });

    testWidgets('scan lands even when the search field has focus',
        (tester) async {
      fakeNow = DateTime(2026, 7, 19, 12);
      final scans = <String>[];
      final node = FocusNode();
      final ctrl = TextEditingController();
      await tester.pumpWidget(
          host(onScan: scans.add, captureNode: node, controller: ctrl));
      node.requestFocus();
      await tester.pump();

      await sendChars(tester, '4006381333931', gapMs: 10);
      fakeNow = fakeNow.add(const Duration(milliseconds: 10));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(scans, ['4006381333931']);

      // But no auto-flush inside the field — fast human typing must not
      // trigger phantom scans there.
      scans.clear();
      await sendChars(tester, 'cola', gapMs: 10);
      await tester.pump(const Duration(milliseconds: 300));
      expect(scans, isEmpty);

      node.dispose();
      ctrl.dispose();
    });
  });
}
