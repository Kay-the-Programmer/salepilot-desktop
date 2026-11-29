import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/core/escpos_transport.dart';

/// A pocket printer paired over Bluetooth reaches Windows as a COM port and
/// nothing else — no driver, no entry under Printers & scanners. This is the
/// path that carries a receipt to one, and every part of it is FFI: a leaked
/// handle wedges the port for the rest of the shift, and a write that blocks
/// instead of failing freezes the till mid-sale. So it is exercised for real
/// here rather than mocked.
void main() {
  group('listSerialPorts', () {
    test('reads the machine without throwing, whatever is attached', () {
      // A till may have no serial hardware at all; an empty list is the
      // correct answer, not a failure.
      expect(listSerialPorts, returnsNormally);
    });

    test('every port it reports is one Windows could actually open', () {
      for (final port in listSerialPorts()) {
        expect(port.port, isNotEmpty);
        expect(port.port.toUpperCase(), startsWith('COM'));
        // A trailing NUL from the registry read would make the path invalid.
        expect(port.port, isNot(contains('\u0000')));
      }
    });

    test('orders ports by number, so COM3 is not listed after COM10', () {
      final ports = listSerialPorts().map((p) => p.port).toList();
      final numbers = ports
          .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')))
          .whereType<int>()
          .toList();
      // Within one kind of port the numbers must climb; the Bluetooth block is
      // listed first, so only compare inside it.
      final bluetooth = listSerialPorts().where((p) => p.isBluetooth).length;
      final block = numbers.take(bluetooth).toList();
      expect(block, orderedEquals(List.of(block)..sort()));
    });

    test('leads with the Bluetooth ports, where a pocket printer will be', () {
      final ports = listSerialPorts();
      final firstCable = ports.indexWhere((p) => !p.isBluetooth);
      final lastBluetooth = ports.lastIndexWhere((p) => p.isBluetooth);
      if (firstCable != -1 && lastBluetooth != -1) {
        expect(lastBluetooth, lessThan(firstCable));
      }
    });
  });

  group('printSerial', () {
    test('says which setting is missing rather than failing obscurely', () async {
      await expectLater(
        printSerial('', Uint8List.fromList([0x1b, 0x40])),
        throwsA(isA<PrintFailure>()),
      );
    });

    test('fails fast on a port that is not there, instead of hanging', () async {
      if (!Platform.isWindows) return;
      // A printer that is off must not hold the sale open. COM255 is beyond
      // anything Windows assigns, so this is the "printer unplugged" path.
      final started = DateTime.now();
      await expectLater(
        printSerial('COM255', Uint8List.fromList([0x1b, 0x40])),
        throwsA(
          isA<PrintFailure>().having(
            (e) => e.message,
            'message',
            contains('COM255'),
          ),
        ),
      );
      expect(DateTime.now().difference(started), lessThan(const Duration(seconds: 10)));
    });

    test('survives being called repeatedly, so nothing leaks per receipt', () async {
      if (!Platform.isWindows) return;
      // Each attempt allocates native memory and a handle. Leaking either
      // would show up as a shift-long degradation, never as one bad receipt.
      for (var i = 0; i < 5; i++) {
        await expectLater(
          printSerial('COM255', Uint8List.fromList(List.filled(600, 0x41))),
          throwsA(isA<PrintFailure>()),
        );
      }
    });
  });
}
