import 'package:shared_preferences/shared_preferences.dart';

/// What happens after a sale is finalized.
///
/// Per-till, not per-store: the counter that prints every receipt and the one
/// that never does can be the same shop. Kept local for that reason.
enum ReceiptMode {
  /// Show the receipt dialog and wait to be dismissed (the original behaviour).
  ask,

  /// Send it straight to the printer and carry on.
  print,

  /// Neither — just confirm the sale, with the receipt one tap away if asked.
  skip;

  static ReceiptMode fromName(String? name) =>
      ReceiptMode.values.firstWhere((m) => m.name == name, orElse: () => ReceiptMode.ask);
}

/// Roll width of the paper in the receipt printer.
///
/// Micro-printers come in two sizes and nothing on the wire announces which is
/// loaded, so the till has to be told. Getting it wrong is immediately visible:
/// an 80mm layout on a 58mm roll loses the right-hand column — which is where
/// the prices are.
enum ReceiptPaperWidth {
  mm58(58, '58 mm'),
  mm80(80, '80 mm');

  const ReceiptPaperWidth(this.millimetres, this.label);

  final int millimetres;
  final String label;

  static ReceiptPaperWidth fromName(String? name) => ReceiptPaperWidth.values
      .firstWhere((w) => w.name == name, orElse: () => ReceiptPaperWidth.mm80);
}

/// Thin wrapper over SharedPreferences for the few values that must survive
/// restarts but live outside the auth secure store and the drift DB — the
/// operator's chosen API server URL, the till's receipt behaviour, and the
/// receipt printer it is wired to.
class AppPrefs {
  AppPrefs(this._prefs);

  final SharedPreferences _prefs;

  static const _kApiBaseUrl = 'api_base_url';
  static const _kReceiptMode = 'receipt_mode';
  static const _kPrinterUrl = 'receipt_printer_url';
  static const _kPrinterName = 'receipt_printer_name';
  static const _kPaperWidth = 'receipt_paper_width';
  static const _kConnection = 'receipt_printer_connection';
  static const _kNetworkHost = 'receipt_printer_host';
  static const _kNetworkPort = 'receipt_printer_port';
  static const _kOpenDrawer = 'receipt_open_drawer';
  static const _kSerialPort = 'receipt_printer_serial_port';
  static const _kSerialBaud = 'receipt_printer_serial_baud';
  static const _kUsbDevicePath = 'receipt_printer_usb_device';
  static const _kUsbAutoDetected = 'receipt_printer_usb_auto_detected';

  /// Defaults to [ReceiptMode.ask] so nothing changes for an existing till
  /// until someone opts out of the dialog.
  ReceiptMode get receiptMode => ReceiptMode.fromName(_prefs.getString(_kReceiptMode));

  Future<void> setReceiptMode(ReceiptMode mode) =>
      _prefs.setString(_kReceiptMode, mode.name);

  /// The chosen printer's system URL, or null while the till has none — in
  /// which case printing falls back to the OS dialog. Per-machine, like the
  /// receipt mode: the printer is physically attached to THIS counter.
  String? get receiptPrinterUrl => _prefs.getString(_kPrinterUrl);

  /// Human-readable name of the chosen printer, kept alongside the url purely
  /// so settings can name it without having to enumerate printers first.
  String? get receiptPrinterName => _prefs.getString(_kPrinterName);

  ReceiptPaperWidth get receiptPaperWidth =>
      ReceiptPaperWidth.fromName(_prefs.getString(_kPaperWidth));

  Future<void> setReceiptPrinter({required String url, required String name}) async {
    await _prefs.setString(_kPrinterUrl, url);
    await _prefs.setString(_kPrinterName, name);
  }

  /// Forget the chosen printer and go back to asking the OS on every receipt.
  Future<void> clearReceiptPrinter() async {
    await _prefs.remove(_kPrinterUrl);
    await _prefs.remove(_kPrinterName);
  }

  Future<void> setReceiptPaperWidth(ReceiptPaperWidth width) =>
      _prefs.setString(_kPaperWidth, width.name);

  /// How the printer is reached — see `PrinterConnection` in escpos_transport.
  /// Stored as a plain name so this file stays free of the transport layer.
  String? get printerConnectionName => _prefs.getString(_kConnection);

  Future<void> setPrinterConnectionName(String name) =>
      _prefs.setString(_kConnection, name);

  /// Host and port for a printer reached over the network.
  String? get printerHost => _prefs.getString(_kNetworkHost);
  int get printerPort => _prefs.getInt(_kNetworkPort) ?? 9100;

  Future<void> setPrinterNetwork({required String host, required int port}) async {
    await _prefs.setString(_kNetworkHost, host);
    await _prefs.setInt(_kNetworkPort, port);
  }

  /// The COM port a pocket or cable printer is reached on, e.g. `COM5`.
  String? get printerSerialPort => _prefs.getString(_kSerialPort);

  /// 9600 is the default every one of these printers ships with. One set
  /// faster still accepts it; it just prints no quicker.
  int get printerBaudRate => _prefs.getInt(_kSerialBaud) ?? 9600;

  Future<void> setPrinterSerial({required String port, int baudRate = 9600}) async {
    await _prefs.setString(_kSerialPort, port);
    await _prefs.setInt(_kSerialBaud, baudRate);
  }

  /// The device path of a USB printer reached directly, with no print queue.
  String? get printerUsbDevicePath => _prefs.getString(_kUsbDevicePath);

  Future<void> setPrinterUsbDevicePath(String devicePath) =>
      _prefs.setString(_kUsbDevicePath, devicePath);

  /// Whether the till has already tried to find a USB printer by itself.
  ///
  /// Auto-detection runs once and then leaves the till alone. Without this a
  /// shopkeeper who deliberately chose something else — the network printer in
  /// the back office, say — would find their choice replaced every launch by
  /// whatever happened to be plugged in.
  bool get usbAutoDetected => _prefs.getBool(_kUsbAutoDetected) ?? false;

  Future<void> setUsbAutoDetected(bool value) =>
      _prefs.setBool(_kUsbAutoDetected, value);

  /// Whether each receipt should pulse the cash drawer wired to the printer.
  bool get openDrawerOnPrint => _prefs.getBool(_kOpenDrawer) ?? false;

  Future<void> setOpenDrawerOnPrint(bool on) => _prefs.setBool(_kOpenDrawer, on);

  // ---------------------------------------------------------------------------
  // ZRA Smart Invoice
  // ---------------------------------------------------------------------------

  /// Whether the ZRA VSDC is installed on THIS computer.
  ///
  /// Per machine AND per shop, which is why the store id is part of the key.
  /// ZRA's VSDC is a Java application on one named counter PC, and only that
  /// machine can file: a till that claims a filing it cannot post has taken
  /// that filing out of the right till's reach until the claim expires. The
  /// same physical computer can be the fiscal machine for the shop it stands
  /// in and have no business filing for another shop the account can reach.
  ///
  /// Three states, and the third is the useful one:
  ///   true  — file from here.
  ///   false — leave it to another till (either probed and found nothing, or
  ///           the operator said so).
  ///   null  — not known yet. The bridge finds out by asking the server where
  ///           the VSDC is and knocking on the address.
  bool? isZraFiscalDevice(String? storeId) =>
      _prefs.getBool(_zraFiscalKey(storeId));

  /// Pass null to forget the answer and have the bridge work it out again.
  Future<void> setZraFiscalDevice(String? storeId, bool? value) async {
    final key = _zraFiscalKey(storeId);
    if (value == null) {
      await _prefs.remove(key);
      return;
    }
    await _prefs.setBool(key, value);
  }

  static String _zraFiscalKey(String? storeId) =>
      'zra_fiscal_device_${storeId ?? 'none'}';

  // ---------------------------------------------------------------------------
  // Small raw cache.
  //
  // For payloads the app wants to show again while offline but must NOT
  // recompute locally — the role scorecard, where a figure this terminal works
  // out for itself would be one nobody can reconcile against the drawer. Kept
  // generic and deliberately tiny: anything that grows belongs in the drift DB.
  // ---------------------------------------------------------------------------

  String? rawString(String key) => _prefs.getString(key);

  Future<void> setRawString(String key, String value) =>
      _prefs.setString(key, value);

  static Future<AppPrefs> load() async => AppPrefs(await SharedPreferences.getInstance());

  String? get apiBaseUrl {
    final raw = _prefs.getString(_kApiBaseUrl);
    return raw == null ? null : normalizeApiBaseUrl(raw);
  }

  Future<void> setApiBaseUrl(String value) =>
      _prefs.setString(_kApiBaseUrl, normalizeApiBaseUrl(value));

  /// Cleans up operator-typed server URLs: trims, defaults a missing scheme to
  /// https, and upgrades http→https for public hosts (the production Caddy
  /// answers plain http with a 308 the app won't follow). Localhost/LAN hosts
  /// keep http so local docker setups still work.
  static String normalizeApiBaseUrl(String value) {
    var v = value.trim();
    if (v.isEmpty) return v;
    if (!v.contains('://')) v = 'https://$v';
    final uri = Uri.tryParse(v);
    if (uri == null) return v;
    if (uri.scheme == 'http' && !_isPrivateHost(uri.host)) {
      v = v.replaceFirst('http://', 'https://');
    }
    return v.endsWith('/') ? v.substring(0, v.length - 1) : v;
  }

  static bool _isPrivateHost(String host) {
    if (host == 'localhost' || host == '127.0.0.1' || host == '::1') {
      return true;
    }
    return host.startsWith('10.') ||
        host.startsWith('192.168.') ||
        RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(host);
  }
}
