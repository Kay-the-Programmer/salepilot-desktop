import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/core/escpos_transport.dart';

/// The path that makes a cheap USB micro-printer work with nothing installed.
///
/// Windows binds `usbprint.sys` to these the moment they are plugged in but
/// creates no print queue, so they are live and addressable while appearing
/// nowhere a shopkeeper would look. Every part of reaching one is FFI — a
/// registry walk, then `CreateFile`/`WriteFile` on a device path — and the
/// failure modes are silent: a leaked handle wedges the printer for the rest of
/// the shift, and a mis-unescaped path fails at `CreateFile` with an error that
/// explains nothing. So it is exercised against the real machine here.
void main() {
  group('usbPrinterPathFromKey', () {
    // This substitution is the entire trick. The registry escapes the leading
    // `\\?\` of the device path as `##?#`; every other `#` is part of the path.
    test('unescapes the registry key into the path CreateFile wants', () {
      const key =
          r'##?#USB#VID_28E9&PID_0289#000000000004#{28d78fad-5a12-11d1-ae5b-0000f803a8c2}';
      expect(
        usbPrinterPathFromKey(key),
        r'\\?\USB#VID_28E9&PID_0289#000000000004#{28d78fad-5a12-11d1-ae5b-0000f803a8c2}',
      );
    });

    test('leaves the inner separators alone', () {
      final path = usbPrinterPathFromKey(
        r'##?#USB#VID_1234&PID_5678#SERIAL#{guid}',
      );
      // Turning these into backslashes too is the obvious wrong fix, and it
      // produces a path that looks plausible and never opens.
      expect(path, contains('USB#VID_1234&PID_5678#SERIAL'));
      expect(path, startsWith(r'\\?\'));
    });

    test('refuses anything that is not a device-interface key', () {
      expect(usbPrinterPathFromKey('USB#VID_1234&PID_5678'), isNull);
      expect(usbPrinterPathFromKey(''), isNull);
      expect(usbPrinterPathFromKey(r'##?#'), isNull);
    });
  });

  group('UsbPrinterInfo', () {
    test('names a printer by its ids, which need no privileges to read', () {
      const info = UsbPrinterInfo(
        devicePath: r'\\?\USB#VID_28E9&PID_0289#0001#{guid}',
        vendorId: '28E9',
        productId: '0289',
      );
      expect(info.label, 'USB printer (28E9:0289)');
    });

    test('still names a printer whose ids could not be parsed', () {
      const info =
          UsbPrinterInfo(devicePath: r'\\?\odd', vendorId: '', productId: '');
      expect(info.label, 'USB printer');
    });
  });

  group('listUsbPrinters', () {
    test('reads the machine without throwing, whatever is attached', () {
      // A till may have no USB printer at all; an empty list is the correct
      // answer, not a failure.
      expect(listUsbPrinters, returnsNormally);
    });

    test('every path it reports is one CreateFile could accept', () {
      for (final printer in listUsbPrinters()) {
        expect(printer.devicePath, startsWith(r'\\?\'));
        // A trailing NUL from the registry read would make the path invalid.
        expect(printer.devicePath, isNot(contains('\u0000')));
        expect(printer.vendorId.length, anyOf(0, 4));
        expect(printer.productId.length, anyOf(0, 4));
      }
    });

    test('probing for openable printers never throws or leaks', () {
      // Called on every settings open and once at startup, so it has to be
      // safe to run repeatedly against devices that may be unplugged.
      expect(openableUsbPrinters, returnsNormally);
      for (var i = 0; i < 5; i++) {
        openableUsbPrinters();
      }
    });
  }, skip: !Platform.isWindows ? 'Windows-only transport' : null);

  group('printUsbPrinter', () {
    test('refuses an empty device path rather than opening nothing', () async {
      await expectLater(
        printUsbPrinter('', Uint8List.fromList([0x1b, 0x40])),
        throwsA(isA<PrintFailure>()),
      );
    });

    test('fails, rather than hangs, on a path no device is behind', () async {
      // A till must find out in milliseconds that its printer is gone, not
      // block the sale behind a handle that never opens.
      await expectLater(
        printUsbPrinter(
          r'\\?\USB#VID_0000&PID_0000#nothing#{28d78fad-5a12-11d1-ae5b-0000f803a8c2}',
          Uint8List.fromList([0x1b, 0x40]),
        ),
        throwsA(isA<PrintFailure>()),
      );
    }, skip: !Platform.isWindows ? 'Windows-only transport' : null);
  });
}
