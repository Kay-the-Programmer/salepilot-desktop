import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import 'logger.dart';

/// Why a receipt did not print, in terms the cashier can act on.
class PrintFailure implements Exception {
  const PrintFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Ways a thermal printer can be reached.
///
/// The driver path renders a page and hands it to the printer's own driver. It
/// works, but it is slow, and it can never cut the paper or kick the cash
/// drawer — those are ESC/POS commands, and a rendered page carries no
/// commands. The two raw paths below send the command stream itself, which is
/// what standard POS software does.
enum PrinterConnection {
  /// Render a page and hand it to the installed Windows driver. The original
  /// behaviour, kept for printers that are genuinely page printers (A4 laser).
  driver,

  /// Send ESC/POS bytes straight to an installed Windows printer, bypassing the
  /// driver's rendering. Works with any printer in Windows' list, including
  /// generic-text and vendor drivers.
  rawWindows,

  /// Send ESC/POS bytes straight to the USB printer device, with no print queue
  /// in between.
  ///
  /// This is the one that makes a cheap micro-printer work out of the box.
  /// Windows binds `usbprint.sys` to anything that identifies as a printer the
  /// moment it is plugged in, but it does not create a print queue — so the
  /// device is live and addressable while appearing nowhere in Printers &
  /// scanners, which leaves [rawWindows] with nothing to open and [driver] with
  /// nothing to list. Meanwhile that same binding is what stops a browser
  /// reaching it, because WebUSB can only claim a WinUSB device.
  ///
  /// The driver does expose a file interface, and writing to it needs no queue,
  /// no vendor driver, no administrator and no third-party tool. That is the
  /// whole difference between "plug it in and it prints" and a support call.
  usbPrinter,

  /// Send ESC/POS bytes straight to a COM port. This is the path for a pocket
  /// or mobile printer: pairing one over Bluetooth gives Windows an outgoing
  /// serial port and nothing else — no driver, no entry under Printers &
  /// scanners — so neither of the paths above can see it. Cheap USB printers
  /// built on a CH340 or CP210x bridge arrive the same way.
  serial,

  /// Send ESC/POS bytes over TCP, which is how a networked printer is reached.
  /// Nearly all of them listen on port 9100.
  network;

  static PrinterConnection fromName(String? name) => PrinterConnection.values
      .firstWhere((c) => c.name == name, orElse: () => PrinterConnection.driver);
}

/// Write raw ESC/POS bytes to a printer installed in Windows.
///
/// Uses the spooler's RAW datatype — `OpenPrinter` → `StartDocPrinter(RAW)` →
/// `WritePrinter`. RAW means "pass these bytes to the device untouched", which
/// is the only way to get a cut or a drawer pulse through a Windows driver, and
/// it prints far faster than rasterising a page.
///
/// This is the piece that makes a counter printer "just work": it needs no
/// vendor-specific driver behaviour, only that Windows knows the device.
Future<void> printRawWindows(String printerName, Uint8List bytes) async {
  if (!Platform.isWindows) {
    throw const PrintFailure('Raw printing is only available on Windows.');
  }

  final handle = calloc<HANDLE>();
  final name = printerName.toNativeUtf16();
  final docInfo = calloc<DOC_INFO_1>();
  final docName = 'SalePilot receipt'.toNativeUtf16();
  final dataType = 'RAW'.toNativeUtf16();
  final buffer = calloc<Uint8>(bytes.length);
  final written = calloc<DWORD>();

  try {
    if (OpenPrinter(name, handle, nullptr) == 0) {
      throw PrintFailure(
        'Windows would not open "$printerName". Check it is still installed '
        'under Settings › Printers & scanners.',
      );
    }

    docInfo.ref
      ..pDocName = docName
      ..pOutputFile = nullptr
      ..pDatatype = dataType;

    if (StartDocPrinter(handle.value, 1, docInfo) == 0) {
      throw PrintFailure('"$printerName" refused the print job.');
    }
    try {
      if (StartPagePrinter(handle.value) == 0) {
        throw PrintFailure('"$printerName" refused the print job.');
      }
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      final ok = WritePrinter(handle.value, buffer, bytes.length, written);
      if (ok == 0 || written.value != bytes.length) {
        throw PrintFailure(
          'Only part of the receipt reached "$printerName". Check it is on and '
          'has paper.',
        );
      }
      EndPagePrinter(handle.value);
    } finally {
      EndDocPrinter(handle.value);
    }
  } on PrintFailure {
    rethrow;
  } catch (e, st) {
    log.w('Raw Windows print failed', error: e, stackTrace: st);
    throw PrintFailure('Could not print to "$printerName".');
  } finally {
    if (handle.value != 0) ClosePrinter(handle.value);
    calloc.free(handle);
    calloc.free(name);
    calloc.free(docInfo);
    calloc.free(docName);
    calloc.free(dataType);
    calloc.free(buffer);
    calloc.free(written);
  }
}

/// Default port for raw printing over a network. Effectively universal.
const int kNetworkPrinterPort = 9100;

/// Write raw ESC/POS bytes to a printer on the network.
///
/// The timeout matters: an unreachable printer must fail in seconds and let the
/// cashier move on, not hang the till behind a TCP connect that can take a
/// minute or more to give up on its own.
Future<void> printNetwork(
  String host,
  int port,
  Uint8List bytes, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  Socket? socket;
  try {
    socket = await Socket.connect(host, port, timeout: timeout);
    socket.add(bytes);
    await socket.flush().timeout(timeout);
  } on TimeoutException {
    throw PrintFailure('$host:$port did not respond. Check the printer is on and on this network.');
  } on SocketException catch (e) {
    log.w('Network print failed', error: e);
    throw PrintFailure('Could not reach $host:$port. Check the printer\'s IP address.');
  } catch (e, st) {
    log.w('Network print failed', error: e, stackTrace: st);
    throw PrintFailure('Could not print to $host:$port.');
  } finally {
    try {
      await socket?.close();
    } catch (_) {
      // The bytes are already flushed; a failure to close cleanly is not a
      // failed receipt and must not be reported as one.
    }
  }
}

/// A printer found by scanning the local network.
class DiscoveredPrinter {
  const DiscoveredPrinter(this.host, this.port);
  final String host;
  final int port;

  @override
  String toString() => '$host:$port';
}

/// Find printers on the local network by knocking on port 9100.
///
/// Asking a shopkeeper for their printer's IP address is the step where setup
/// usually stalls — it is not written on the box, and the self-test slip that
/// carries it is easy to miss. Scanning the subnet the till is already on
/// removes the question entirely.
///
/// Every address is probed at once rather than in sequence: a /24 walked one
/// host at a time would take minutes, and nobody waits that long during setup.
Future<List<DiscoveredPrinter>> discoverNetworkPrinters({
  int port = kNetworkPrinterPort,
  Duration timeout = const Duration(milliseconds: 400),
}) async {
  final prefixes = await _localSubnetPrefixes();
  if (prefixes.isEmpty) return const [];

  final found = <DiscoveredPrinter>[];
  for (final prefix in prefixes) {
    final probes = <Future<void>>[];
    for (var host = 1; host <= 254; host++) {
      final address = '$prefix$host';
      probes.add(() async {
        try {
          final socket = await Socket.connect(address, port, timeout: timeout);
          // Something is listening on the printing port. That is as much as a
          // probe can honestly establish — sending bytes to identify it would
          // print a stray slip on every real printer found.
          found.add(DiscoveredPrinter(address, port));
          socket.destroy();
        } catch (_) {
          // Nothing there, which is the answer for almost every address.
        }
      }());
    }
    await Future.wait(probes);
  }

  found.sort((a, b) => a.host.compareTo(b.host));
  return found;
}

/// The `x.y.z.` prefixes of the IPv4 networks this machine is on.
///
/// Limited to private ranges: a till on a public address must not start
/// port-scanning its ISP's neighbours.
Future<List<String>> _localSubnetPrefixes() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    final prefixes = <String>{};
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        final parts = addr.address.split('.');
        if (parts.length != 4) continue;
        if (!_isPrivateIPv4(parts)) continue;
        prefixes.add('${parts[0]}.${parts[1]}.${parts[2]}.');
      }
    }
    return prefixes.toList();
  } catch (e) {
    log.w('Could not list network interfaces', error: e);
    return const [];
  }
}

bool _isPrivateIPv4(List<String> parts) {
  final a = int.tryParse(parts[0]) ?? 0;
  final b = int.tryParse(parts[1]) ?? 0;
  if (a == 10) return true;
  if (a == 192 && b == 168) return true;
  if (a == 172 && b >= 16 && b <= 31) return true;
  return false;
}

/// Names that mark a printer as a thermal receipt printer rather than a page
/// printer, so settings can preselect the right one instead of making the
/// operator recognise "POS-58" among their office printers.
const List<String> _thermalHints = [
  'pos', 'thermal', 'receipt', 'ticket',
  'xp-', 'xprinter', 'epson tm', 'tm-t', 'tm-u',
  'rp80', 'rp58', 'zj-', 'gp-', 'srp-', 'mht',
  '58mm', '80mm', 'escpos', 'esc/pos',
];

/// Whether [printerName] looks like a thermal receipt printer.
bool looksThermal(String printerName) {
  final n = printerName.toLowerCase();
  return _thermalHints.any(n.contains);
}

/// The roll width a printer's name implies, or null when it says nothing.
///
/// Model names almost always carry the width ("POS-58", "XP-80C"), and reading
/// it saves the operator getting the single most consequential setting wrong.
int? guessPaperWidth(String printerName) {
  final n = printerName.toLowerCase();
  if (n.contains('58')) return 58;
  if (n.contains('80')) return 80;
  return null;
}

/// A COM port Windows knows about, and what it appears to be attached to.
class SerialPortInfo {
  const SerialPortInfo(this.port, {required this.isBluetooth});

  /// The port as Windows names it, e.g. `COM5`.
  final String port;

  /// Windows created this port for a paired Bluetooth device. Worth knowing:
  /// it is almost always the pocket printer the operator is looking for, and
  /// pairing typically produces two ports of which only one is outgoing.
  final bool isBluetooth;

  @override
  String toString() => isBluetooth ? '$port (Bluetooth)' : port;
}

/// Every serial port on this machine, from Windows' own device map.
///
/// Enumerating beats asking: "which COM port is my printer on" is not something
/// a shopkeeper can answer, and the alternative — opening COM1 through COM32 to
/// see which exist — disturbs whatever else is on those ports.
///
/// `HKLM\HARDWARE\DEVICEMAP\SERIALCOMM` maps a driver's device path to the port
/// name, and the device path is what marks a Bluetooth link: the Windows RFCOMM
/// driver names its ports `\Device\BthModem0` and friends.
List<SerialPortInfo> listSerialPorts() {
  if (!Platform.isWindows) return const [];

  const serialCommKey = r'HARDWARE\DEVICEMAP\SERIALCOMM';
  const keyRead = 0x20019; // KEY_READ

  final hKey = calloc<IntPtr>();
  final subKey = serialCommKey.toNativeUtf16();
  // Value names and data are both short here, but the buffers are sized to the
  // registry's own maximums so a long driver path cannot truncate a port name.
  const nameCapacity = 16384;
  const dataCapacity = 1024;
  final name = calloc<Uint16>(nameCapacity).cast<Utf16>();
  final nameLength = calloc<Uint32>();
  final type = calloc<Uint32>();
  final data = calloc<Uint8>(dataCapacity);
  final dataLength = calloc<Uint32>();

  final ports = <SerialPortInfo>[];
  try {
    if (RegOpenKeyEx(HKEY_LOCAL_MACHINE, subKey, 0, keyRead, hKey) !=
        ERROR_SUCCESS) {
      // The key is absent on a machine that has never had a serial device.
      return const [];
    }
    for (var index = 0;; index++) {
      nameLength.value = nameCapacity;
      dataLength.value = dataCapacity;
      final result = RegEnumValue(
        hKey.value,
        index,
        name,
        nameLength,
        nullptr,
        type,
        data,
        dataLength,
      );
      if (result != ERROR_SUCCESS) break; // ERROR_NO_MORE_ITEMS, or a bad read.
      if (type.value != REG_SZ) continue;

      final devicePath = name.toDartString(length: nameLength.value);
      final port = data
          .cast<Utf16>()
          .toDartString(length: dataLength.value ~/ 2)
          .replaceAll('\u0000', '')
          .trim();
      if (port.isEmpty) continue;

      final lower = devicePath.toLowerCase();
      ports.add(SerialPortInfo(
        port,
        isBluetooth: lower.contains('bth') || lower.contains('bluetooth'),
      ));
    }
  } catch (e, st) {
    log.w('Could not list serial ports', error: e, stackTrace: st);
  } finally {
    if (hKey.value != 0) RegCloseKey(hKey.value);
    calloc.free(hKey);
    calloc.free(subKey);
    calloc.free(name.cast());
    calloc.free(nameLength);
    calloc.free(type);
    calloc.free(data);
    calloc.free(dataLength);
  }

  // Bluetooth first: on a till that also has a USB-serial adapter, the pocket
  // printer is the one being looked for.
  ports.sort((a, b) {
    if (a.isBluetooth != b.isBluetooth) return a.isBluetooth ? -1 : 1;
    // By number, not by name: sorting the text puts COM10 above COM3, which
    // reads as a mistake to anyone scanning the list for their port.
    return _portNumber(a.port).compareTo(_portNumber(b.port));
  });
  return ports;
}


/// The digits in a port name, for ordering. Anything unparseable sorts last
/// rather than throwing — the port is still perfectly usable.
int _portNumber(String port) =>
    int.tryParse(port.replaceAll(RegExp(r'[^0-9]'), '')) ?? 1 << 20;

/// Bytes per write to a COM port, and the pause between them.
///
/// A receipt is small, but the driver buffer behind a Bluetooth SPP port is not
/// always large, and a serial overrun is silent — the printer simply omits the
/// bytes it could not take. Feeding it in measured pieces costs a few tens of
/// milliseconds and removes a failure the cashier would otherwise discover by
/// reading a half-printed receipt.
const int _serialChunkBytes = 512;
const Duration _serialChunkPause = Duration(milliseconds: 10);

/// Write raw ESC/POS bytes to a printer on a COM port.
///
/// Runs on its own isolate. At 9600 baud a receipt takes a second or two to
/// clock out, and `WriteFile` on a serial handle blocks until it has — on the
/// UI isolate that is a visibly frozen till on every sale.
Future<void> printSerial(
  String portName,
  Uint8List bytes, {
  int baudRate = 9600,
}) async {
  if (!Platform.isWindows) {
    throw const PrintFailure('Serial printing is only available on Windows.');
  }
  if (portName.isEmpty) {
    throw const PrintFailure('No COM port set. Choose one in Receipt printer settings.');
  }

  // The failure comes back as a message rather than an exception: only simple
  // values cross an isolate boundary reliably.
  final failure = await Isolate.run(
    () => _writeSerialBlocking(portName, bytes, baudRate),
  );
  if (failure != null) throw PrintFailure(failure);
}

/// The blocking half of [printSerial]. Returns null on success, or why not.
String? _writeSerialBlocking(String portName, Uint8List bytes, int baudRate) {
  // The `\.\` prefix is required for COM10 and above and harmless below it,
  // so it is always used rather than sometimes.
  final path = r'\.\' + portName;
  final name = path.toNativeUtf16();
  final dcb = calloc<DCB>();
  final timeouts = calloc<COMMTIMEOUTS>();
  final buffer = calloc<Uint8>(_serialChunkBytes);
  final written = calloc<Uint32>();
  var handle = INVALID_HANDLE_VALUE;

  try {
    handle = CreateFile(
      name,
      GENERIC_WRITE,
      0, // Exclusive: two writers on one port produce one garbled receipt.
      nullptr,
      OPEN_EXISTING,
      FILE_ATTRIBUTE_NORMAL,
      0,
    );
    if (handle == INVALID_HANDLE_VALUE) {
      return 'Could not open $portName. Check the printer is switched on and '
          'paired, and that no other program is using the port.';
    }

    // Start from the port's current state so only what matters is overridden.
    dcb.ref.DCBlength = sizeOf<DCB>();
    if (GetCommState(handle, dcb) == 0) {
      return '$portName is not a serial port this till can print to.';
    }
    dcb.ref
      ..BaudRate = baudRate
      ..ByteSize = 8
      ..Parity = NOPARITY
      ..StopBits = ONESTOPBIT
      // fBinary, plus DTR and RTS held high, and no flow control. Bluetooth
      // SPP handles flow control below this layer, and a printer left waiting
      // on a handshake line that nothing drives simply never prints.
      ..bitfield = 0x1011;
    if (SetCommState(handle, dcb) == 0) {
      return 'Could not configure $portName at $baudRate baud.';
    }

    // A printer that is off must fail in seconds and let the cashier move on,
    // not block the sale behind a write that never completes.
    timeouts.ref
      ..ReadIntervalTimeout = 0
      ..ReadTotalTimeoutMultiplier = 0
      ..ReadTotalTimeoutConstant = 0
      ..WriteTotalTimeoutMultiplier = 5
      ..WriteTotalTimeoutConstant = 3000;
    SetCommTimeouts(handle, timeouts);

    for (var offset = 0; offset < bytes.length; offset += _serialChunkBytes) {
      final end = (offset + _serialChunkBytes).clamp(0, bytes.length);
      final length = end - offset;
      buffer.asTypedList(length).setAll(0, bytes.sublist(offset, end));
      written.value = 0;
      final ok = WriteFile(handle, buffer, length, written, nullptr);
      if (ok == 0 || written.value != length) {
        return 'Only part of the receipt reached $portName. Check the printer '
            'is on, in range, and has paper.';
      }
      if (end < bytes.length) sleep(_serialChunkPause);
    }
    return null;
  } catch (_) {
    return 'Could not print to $portName.';
  } finally {
    if (handle != INVALID_HANDLE_VALUE) CloseHandle(handle);
    calloc.free(name);
    calloc.free(dcb);
    calloc.free(timeouts);
    calloc.free(buffer);
    calloc.free(written);
  }
}

// ── USB printer device interface ──

/// The interface class `usbprint.sys` publishes its devices under.
///
/// Fixed by Windows and identical on every machine, which is what makes this
/// path enumerable without knowing anything about the printer in advance.
const String _usbPrintInterfaceGuid = '{28d78fad-5a12-11d1-ae5b-0000f803a8c2}';

/// A USB printer reachable directly, without a print queue.
class UsbPrinterInfo {
  const UsbPrinterInfo({
    required this.devicePath,
    required this.vendorId,
    required this.productId,
  });

  /// The device path to open.
  final String devicePath;

  /// USB vendor and product ids, four hex digits each. Empty only when the key
  /// was malformed.
  final String vendorId;
  final String productId;

  /// What to show the operator.
  ///
  /// Built from the ids rather than the device's friendly name on purpose: that
  /// name sits under a registry key that needs administrator rights to read,
  /// and a till that only prints when run as admin is not plug and play.
  String get label =>
      vendorId.isEmpty ? 'USB printer' : 'USB printer ($vendorId:$productId)';

  @override
  String toString() => label;
}

final RegExp _vidPid = RegExp(r'VID_([0-9A-Fa-f]{4})&PID_([0-9A-Fa-f]{4})');

/// Turn a device-class key name into the path `CreateFile` wants.
///
/// The registry stores the interface as `##?#USB#VID_28E9&PID_0289#0001#{guid}`
/// — the device path with its leading `\\?\` escaped. Only that prefix differs;
/// every other `#` is part of the path and must be left alone.
///
/// Separated out so it can be tested with no printer attached. This
/// substitution is the whole trick, and getting it wrong fails at `CreateFile`
/// with an error that explains nothing.
String? usbPrinterPathFromKey(String key) {
  if (!key.startsWith(r'##?#')) return null;
  final rest = key.substring(4);
  if (rest.isEmpty) return null;
  return r'\\?\' + rest;
}

/// Every USB printer this machine has published an interface for.
///
/// Read from the registry rather than through SetupAPI: the device class key
/// lists exactly what `usbprint.sys` has published, the key name *is* the
/// device path once unescaped, and reading it needs no privileges.
///
/// Presence here means Windows published the interface at some point, not that
/// the printer is plugged in right now — an unplugged device leaves its key
/// behind. Use [openableUsbPrinters] when that difference matters.
List<UsbPrinterInfo> listUsbPrinters() {
  if (!Platform.isWindows) return const [];

  final subKey = r'SYSTEM\CurrentControlSet\Control\DeviceClasses\' +
      _usbPrintInterfaceGuid;
  const keyRead = 0x20019; // KEY_READ
  const nameCapacity = 16384;

  final hKey = calloc<IntPtr>();
  final path = subKey.toNativeUtf16();
  final name = calloc<Uint16>(nameCapacity).cast<Utf16>();
  final nameLength = calloc<Uint32>();

  final printers = <UsbPrinterInfo>[];
  try {
    if (RegOpenKeyEx(HKEY_LOCAL_MACHINE, path, 0, keyRead, hKey) !=
        ERROR_SUCCESS) {
      // Absent on a machine that has never had a USB printer attached.
      return const [];
    }
    for (var index = 0;; index++) {
      nameLength.value = nameCapacity;
      final result = RegEnumKeyEx(
        hKey.value,
        index,
        name,
        nameLength,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
      );
      if (result != ERROR_SUCCESS) break; // ERROR_NO_MORE_ITEMS, or a bad read.

      final key = name.toDartString(length: nameLength.value);
      final devicePath = usbPrinterPathFromKey(key);
      if (devicePath == null) continue;

      final match = _vidPid.firstMatch(key);
      printers.add(UsbPrinterInfo(
        devicePath: devicePath,
        vendorId: match?.group(1)?.toUpperCase() ?? '',
        productId: match?.group(2)?.toUpperCase() ?? '',
      ));
    }
  } catch (e, st) {
    log.w('Could not list USB printers', error: e, stackTrace: st);
  } finally {
    if (hKey.value != 0) RegCloseKey(hKey.value);
    calloc.free(hKey);
    calloc.free(path);
    calloc.free(name.cast());
    calloc.free(nameLength);
  }
  return printers;
}

/// Whether this device path can be opened for writing. Writes nothing.
bool canOpenUsbPrinter(String devicePath) {
  if (!Platform.isWindows) return false;
  final name = devicePath.toNativeUtf16();
  var handle = INVALID_HANDLE_VALUE;
  try {
    handle = CreateFile(
      name,
      GENERIC_WRITE,
      FILE_SHARE_READ | FILE_SHARE_WRITE,
      nullptr,
      OPEN_EXISTING,
      FILE_ATTRIBUTE_NORMAL,
      0,
    );
    return handle != INVALID_HANDLE_VALUE;
  } catch (_) {
    return false;
  } finally {
    if (handle != INVALID_HANDLE_VALUE) CloseHandle(handle);
    calloc.free(name);
  }
}

/// The USB printers that actually answer right now.
///
/// Opening is the only honest test of whether a printer is attached and free:
/// the registry remembers devices unplugged months ago, and a till that
/// auto-selects one of those looks broken for a reason nobody can see.
List<UsbPrinterInfo> openableUsbPrinters() =>
    listUsbPrinters().where((p) => canOpenUsbPrinter(p.devicePath)).toList();

/// Bytes per write to the printer device, and the pause between them.
///
/// Same reasoning as the serial path: the bulk endpoint behind a cheap
/// micro-printer has a small buffer, and an overrun is silent — the printer
/// drops what it could not take and the receipt comes out short.
const int _usbChunkBytes = 4096;
const Duration _usbChunkPause = Duration(milliseconds: 5);

/// Write raw ESC/POS bytes straight to a USB printer, with no print queue.
///
/// On its own isolate for the same reason as the serial path: `WriteFile` on a
/// printer handle blocks until the device takes the bytes, and on the UI
/// isolate that is a till which freezes on every sale.
Future<void> printUsbPrinter(String devicePath, Uint8List bytes) async {
  if (!Platform.isWindows) {
    throw const PrintFailure('USB printing is only available on Windows.');
  }
  if (devicePath.isEmpty) {
    throw const PrintFailure(
      'No USB printer chosen. Open Receipt printer settings and pick one.',
    );
  }

  final failure = await Isolate.run(
    () => _writeUsbPrinterBlocking(devicePath, bytes),
  );
  if (failure != null) throw PrintFailure(failure);
}

/// The blocking half of [printUsbPrinter]. Returns null on success, or why not.
String? _writeUsbPrinterBlocking(String devicePath, Uint8List bytes) {
  final name = devicePath.toNativeUtf16();
  final buffer = calloc<Uint8>(_usbChunkBytes);
  final written = calloc<Uint32>();
  var handle = INVALID_HANDLE_VALUE;

  try {
    handle = CreateFile(
      name,
      GENERIC_WRITE,
      // Shared rather than exclusive: Windows may hold its own handle on the
      // device, and refusing to share would fail on a printer that works.
      FILE_SHARE_READ | FILE_SHARE_WRITE,
      nullptr,
      OPEN_EXISTING,
      FILE_ATTRIBUTE_NORMAL,
      0,
    );
    if (handle == INVALID_HANDLE_VALUE) {
      return 'Could not open the USB printer. Check it is plugged in and '
          'switched on, and that no other program is printing to it.';
    }

    for (var offset = 0; offset < bytes.length; offset += _usbChunkBytes) {
      final end = (offset + _usbChunkBytes).clamp(0, bytes.length);
      final length = end - offset;
      buffer.asTypedList(length).setAll(0, bytes.sublist(offset, end));
      written.value = 0;
      final ok = WriteFile(handle, buffer, length, written, nullptr);
      if (ok == 0 || written.value != length) {
        return 'Only part of the receipt reached the USB printer. Check it is '
            'on and has paper.';
      }
      if (end < bytes.length) sleep(_usbChunkPause);
    }
    return null;
  } catch (_) {
    return 'Could not print to the USB printer.';
  } finally {
    if (handle != INVALID_HANDLE_VALUE) CloseHandle(handle);
    calloc.free(name);
    calloc.free(buffer);
    calloc.free(written);
  }
}
