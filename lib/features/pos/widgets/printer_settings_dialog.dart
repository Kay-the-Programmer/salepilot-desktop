import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';

import '../../../app_providers.dart';
import '../../../core/app_prefs.dart';
import '../../../core/escpos_transport.dart';
import '../../../core/theme.dart';
import '../../auth/auth_controller.dart';

/// Point this till at the receipt printer on its counter.
///
/// Choosing one turns printing silent — receipts go straight to it instead of
/// raising the OS print dialog on every sale. Until one is chosen the till
/// keeps its old behaviour, so nothing breaks for a counter that has not been
/// set up yet.
class PrinterSettingsDialog extends ConsumerStatefulWidget {
  const PrinterSettingsDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const PrinterSettingsDialog(),
    );
  }

  @override
  ConsumerState<PrinterSettingsDialog> createState() => _PrinterSettingsDialogState();
}

class _PrinterSettingsDialogState extends ConsumerState<PrinterSettingsDialog> {
  Future<List<Printer>>? _printers;
  String? _selectedUrl;
  late ReceiptPaperWidth _width;
  late PrinterConnection _connection;
  late final TextEditingController _host;
  late final TextEditingController _port;
  String? _serialPort;
  late int _serialBaud;
  List<SerialPortInfo> _serialPorts = const [];
  String? _usbDevice;
  List<UsbPrinterInfo> _usbPrinters = const [];
  late bool _drawer;
  bool _testing = false;
  bool _scanning = false;
  List<DiscoveredPrinter> _discovered = const [];
  String? _message;
  bool _messageIsError = false;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(appPrefsProvider);
    _selectedUrl = prefs.receiptPrinterUrl;
    _width = prefs.receiptPaperWidth;
    _connection = PrinterConnection.fromName(prefs.printerConnectionName);
    _drawer = prefs.openDrawerOnPrint;
    _host = TextEditingController(text: prefs.printerHost ?? '');
    _port = TextEditingController(text: '${prefs.printerPort}');
    _serialPort = prefs.printerSerialPort;
    _serialBaud = prefs.printerBaudRate;
    // Reading the device map is a registry lookup, not an enumeration of
    // hardware, so it is cheap enough to do synchronously as the dialog opens.
    _serialPorts = listSerialPorts();
    _usbDevice = prefs.printerUsbDevicePath;
    // Also cheap: a registry read, then one open-and-close per candidate to
    // drop the devices that are remembered but no longer plugged in.
    _usbPrinters = openableUsbPrinters();
    _printers = ref.read(receiptPrinterProvider).available();
    _preselectThermal();
  }

  /// On a till that has never been set up, if exactly one printer looks like a
  /// receipt printer, choose it. Setup then reduces to pressing Test print —
  /// which is the difference between "it works" and a support call.
  Future<void> _preselectThermal() async {
    // A USB printer reachable directly beats everything else here, because it
    // needs nothing installed: no queue, no driver, no pairing. If exactly one
    // is plugged in and this till has nothing set up, that is the printer.
    if (_selectedUrl == null &&
        _usbDevice == null &&
        _serialPort == null &&
        _usbPrinters.length == 1) {
      setState(() {
        _connection = PrinterConnection.usbPrinter;
        _usbDevice = _usbPrinters.single.devicePath;
        _width = ReceiptPaperWidth.mm58; // what micro-printers load
      });
      return;
    }

    if (_selectedUrl != null) return; // already configured; leave it alone
    final printers = await _printers ?? const <Printer>[];
    final thermal = printers.where((p) => looksThermal(p.name)).toList();
    if (!mounted) return;
    if (thermal.length == 1) {
      _selectPrinter(thermal.single.url, printers);
      return;
    }
    // No thermal printer in Windows' list, but a Bluetooth device paired to
    // this till: that is a pocket printer, and it is the only thing it could
    // be. Pointing at it here saves the operator learning what a COM port is.
    if (thermal.isEmpty && _serialPort == null) {
      final bluetooth = _serialPorts.where((p) => p.isBluetooth).toList();
      if (bluetooth.length == 1) {
        setState(() {
          _connection = PrinterConnection.serial;
          _serialPort = bluetooth.single.port;
          _width = ReceiptPaperWidth.mm58; // what pocket printers load
        });
      }
    }
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  /// Picking a printer sets the things that follow from it: a thermal model
  /// wants the raw path, and its name almost always states the roll width.
  /// Guessing here is what stops the two most common setup mistakes — leaving
  /// it on the driver path, and printing 80mm on a 58mm roll.
  void _selectPrinter(String? url, List<Printer> printers) {
    setState(() {
      _selectedUrl = url;
      if (url == null) return;
      final chosen = printers.where((p) => p.url == url).firstOrNull;
      final name = chosen?.name ?? '';
      if (looksThermal(name)) {
        _connection = PrinterConnection.rawWindows;
        final guessed = guessPaperWidth(name);
        if (guessed == 58) _width = ReceiptPaperWidth.mm58;
        if (guessed == 80) _width = ReceiptPaperWidth.mm80;
      }
    });
  }

  Future<void> _scanNetwork() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _message = null;
      _discovered = const [];
    });
    try {
      final found = await discoverNetworkPrinters();
      if (!mounted) return;
      setState(() {
        _discovered = found;
        if (found.isEmpty) {
          _message = 'No printers answered on this network. Check the printer is '
              'switched on and plugged into the same network as this till.';
          _messageIsError = true;
        }
        // One answer is almost certainly the printer — fill it in rather than
        // making the operator retype what was just found.
        if (found.length == 1) {
          _host.text = found.single.host;
          _port.text = '${found.single.port}';
        }
      });
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  void _refresh() {
    setState(() {
      _message = null;
      _serialPorts = listSerialPorts();
      _usbPrinters = openableUsbPrinters();
      _printers = ref.read(receiptPrinterProvider).available();
    });
  }

  Future<void> _save(List<Printer> printers) async {
    final prefs = ref.read(appPrefsProvider);
    await prefs.setReceiptPaperWidth(_width);
    await prefs.setPrinterConnectionName(_connection.name);
    await prefs.setOpenDrawerOnPrint(_drawer);
    await prefs.setPrinterNetwork(
      host: _host.text.trim(),
      port: int.tryParse(_port.text.trim()) ?? kNetworkPrinterPort,
    );
    await prefs.setPrinterSerial(port: _serialPort ?? '', baudRate: _serialBaud);
    await prefs.setPrinterUsbDevicePath(_usbDevice ?? '');
    // Any deliberate visit to this dialog settles the question auto-detection
    // exists to answer, so it must not run again and second-guess the choice.
    await prefs.setUsbAutoDetected(true);

    final url = _selectedUrl;
    if (url == null) {
      await prefs.clearReceiptPrinter();
    } else {
      final chosen = printers.where((p) => p.url == url).firstOrNull;
      await prefs.setReceiptPrinter(url: url, name: chosen?.name ?? url);
    }
  }

  /// Save first, then print — the test has to exercise the settings as they
  /// will actually be used, not the ones that were in place when the dialog
  /// opened. Otherwise it proves nothing about the change just made.
  Future<void> _test(List<Printer> printers) async {
    // Two clicks used to send two test pages.
    if (_testing) return;
    setState(() {
      _testing = true;
      _message = null;
    });
    try {
      await _save(printers);
      await ref.read(receiptPrinterProvider).printTestPage();
      if (!mounted) return;
      setState(() {
        _message = 'Test sent. Check the paper.';
        _messageIsError = false;
      });
    } on PrintFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _message = e.message;
        _messageIsError = true;
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  /// Choose the COM port a pocket printer is paired on.
  ///
  /// Windows hands a paired Bluetooth printer nothing but a serial port, so
  /// this list — not the printer list above — is where such a printer appears.
  /// The ports it creates are marked, because a till may also have a USB-serial
  /// adapter on it and the two are indistinguishable by number alone.
  /// Pick a USB printer that Windows has published but not installed.
  ///
  /// Usually there is exactly one and it is already selected, so this is a
  /// confirmation rather than a decision — which is the point.
  Widget _usbPicker(ColorScheme scheme) {
    if (_usbPrinters.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(AppTokens.s3),
        decoration: BoxDecoration(
          color: scheme.errorContainer.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        ),
        child: Text(
          'No USB printer found. Plug the printer in, switch it on, then press '
          'Refresh. Nothing needs to be installed first — Windows recognises a '
          'receipt printer on its own.',
          style: TextStyle(fontSize: 12, color: scheme.onSurface),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 200),
          child: RadioGroup<String?>(
            groupValue: _usbDevice,
            onChanged: (v) => setState(() => _usbDevice = v),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final p in _usbPrinters)
                  RadioListTile<String?>(
                    value: p.devicePath,
                    dense: true,
                    secondary: const Icon(Icons.usb, size: 20),
                    title: Text(p.label),
                    subtitle: const Text(
                      'Plugged in and ready — nothing to install',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _serialPicker(ColorScheme scheme) {
    if (_serialPorts.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(AppTokens.s3),
        decoration: BoxDecoration(
          color: scheme.errorContainer.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        ),
        child: Text(
          'No COM ports on this till. Switch the printer on, pair it under '
          'Settings › Bluetooth & devices, then press Refresh. Pairing usually '
          'creates two ports — the outgoing one is the printer.',
          style: TextStyle(fontSize: 12, color: scheme.onSurface),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 200),
          child: RadioGroup<String?>(
            groupValue: _serialPort,
            onChanged: (v) => setState(() => _serialPort = v),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final p in _serialPorts)
                  RadioListTile<String?>(
                    value: p.port,
                    dense: true,
                    secondary: Icon(
                      p.isBluetooth ? Icons.bluetooth : Icons.cable,
                      size: 20,
                    ),
                    title: Text(p.port),
                    subtitle: Text(
                      p.isBluetooth
                          ? 'Paired Bluetooth device'
                          : 'Cable or USB-serial adapter',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppTokens.s2),
        Row(
          children: [
            Text('Speed', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            const SizedBox(width: AppTokens.s3),
            DropdownButton<int>(
              value: _serialBaud,
              isDense: true,
              items: const [
                DropdownMenuItem(value: 9600, child: Text('9600')),
                DropdownMenuItem(value: 19200, child: Text('19200')),
                DropdownMenuItem(value: 38400, child: Text('38400')),
                DropdownMenuItem(value: 57600, child: Text('57600')),
                DropdownMenuItem(value: 115200, child: Text('115200')),
              ],
              onChanged: (v) => setState(() => _serialBaud = v ?? 9600),
            ),
            const SizedBox(width: AppTokens.s3),
            Expanded(
              child: Text(
                // Bluetooth ignores this outright; a cable printer does not,
                // and a mismatch there prints a page of accented punctuation.
                'Leave at 9600 unless the printer says otherwise.',
                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return AlertDialog(
      title: const Text('Receipt printer'),
      content: SizedBox(
        width: 560,
        child: FutureBuilder<List<Printer>>(
          future: _printers,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 220,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final printers = snap.data ?? const <Printer>[];

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Receipts print straight to the printer chosen here, with no '
                  'dialog. This is set per till, not per store.',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: AppTokens.s3),

                // How the printer is reached. Raw is the right default for
                // thermal hardware: it is faster, and it is the only path that
                // can cut the paper or open the cash drawer.
                SegmentedButton<PrinterConnection>(
                  segments: const [
                    ButtonSegment(
                      value: PrinterConnection.usbPrinter,
                      label: Text('USB'),
                      icon: Icon(Icons.usb, size: 16),
                    ),
                    ButtonSegment(
                      value: PrinterConnection.rawWindows,
                      label: Text('Windows'),
                      icon: Icon(Icons.print_outlined, size: 16),
                    ),
                    ButtonSegment(
                      value: PrinterConnection.serial,
                      label: Text('Bluetooth'),
                      icon: Icon(Icons.bluetooth, size: 16),
                    ),
                    ButtonSegment(
                      value: PrinterConnection.network,
                      label: Text('Network'),
                      icon: Icon(Icons.lan_outlined, size: 16),
                    ),
                    ButtonSegment(
                      value: PrinterConnection.driver,
                      label: Text('Driver'),
                      icon: Icon(Icons.description_outlined, size: 16),
                    ),
                  ],
                  selected: {_connection},
                  onSelectionChanged: (v) => setState(() => _connection = v.first),
                ),
                const SizedBox(height: AppTokens.s2),
                Text(
                  switch (_connection) {
                    PrinterConnection.usbPrinter =>
                      'For a receipt printer plugged in by USB. Nothing to install — it prints straight to the device, cuts the paper and can open the cash drawer.',
                    PrinterConnection.rawWindows =>
                      'For a printer already set up in Windows. Sends receipt commands straight to it. Cuts the paper, and can open the cash drawer.',
                    PrinterConnection.serial =>
                      'For a pocket or mobile printer. Pair it in Windows Bluetooth settings first — that creates the COM port listed below.',
                    PrinterConnection.network =>
                      'For a printer with its own IP address. Several tills can share one printer this way.',
                    PrinterConnection.driver =>
                      'Renders a page and hands it to the Windows driver. Slower, and cannot cut or open the drawer — use only for a normal page printer.',
                  },
                  style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: AppTokens.s3),

                if (_connection == PrinterConnection.usbPrinter)
                  _usbPicker(scheme)
                else if (_connection == PrinterConnection.serial)
                  _serialPicker(scheme)
                else if (printers.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(AppTokens.s3),
                    decoration: BoxDecoration(
                      color: scheme.errorContainer.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                    ),
                    child: Text(
                      'No printers found. Install the printer in Windows first — '
                      'once it appears in Settings › Printers & scanners it will '
                      'show up here.',
                      style: TextStyle(fontSize: 12, color: scheme.onSurface),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: RadioGroup<String?>(
                      groupValue: _selectedUrl,
                      onChanged: (v) => _selectPrinter(v, printers),
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          // Always offered: a till that would rather keep the
                          // OS dialog must be able to get back to it.
                          const RadioListTile<String?>(
                            value: null,
                            dense: true,
                            title: Text('Ask every time (system dialog)'),
                            subtitle: Text(
                              'The current behaviour — choose the printer on each receipt.',
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                          for (final p in printers)
                            RadioListTile<String?>(
                              value: p.url,
                              dense: true,
                              title: Text(p.name),
                              subtitle: Text(
                                [
                                  if (p.isDefault) 'System default',
                                  if (!p.isAvailable) 'Currently offline',
                                ].join(' · '),
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),

                if (_connection == PrinterConnection.network) ...[
                  const SizedBox(height: AppTokens.s3),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _host,
                          decoration: const InputDecoration(
                            labelText: 'Printer IP address',
                            hintText: '192.168.1.50',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppTokens.s2),
                      Expanded(
                        child: TextField(
                          controller: _port,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Port',
                            hintText: '9100',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: AppTokens.s1),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _scanning
                                ? 'Looking for printers on this network…'
                                : 'Almost every network printer listens on 9100.',
                            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _scanning ? null : _scanNetwork,
                          icon: const Icon(Icons.wifi_find, size: 18),
                          label: Text(_scanning ? 'Scanning…' : 'Find printers'),
                        ),
                      ],
                    ),
                  ),
                  // Anything answering on the printing port. Offered as a list
                  // because a shop can have more than one, and the address is
                  // otherwise something nobody has to hand.
                  for (final d in _discovered)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.print_outlined, size: 20),
                      title: Text(d.host, style: const TextStyle(fontSize: 13)),
                      subtitle: Text('Port ${d.port}', style: const TextStyle(fontSize: 11)),
                      trailing: TextButton(
                        onPressed: () => setState(() {
                          _host.text = d.host;
                          _port.text = '${d.port}';
                        }),
                        child: const Text('Use'),
                      ),
                    ),
                ],

                const SizedBox(height: AppTokens.s3),
                Row(
                  children: [
                    Text('Paper width', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                    const SizedBox(width: AppTokens.s3),
                    SegmentedButton<ReceiptPaperWidth>(
                      segments: [
                        for (final w in ReceiptPaperWidth.values)
                          ButtonSegment(value: w, label: Text(w.label)),
                      ],
                      selected: {_width},
                      onSelectionChanged: (s) => setState(() => _width = s.first),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _refresh,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('Refresh'),
                    ),
                  ],
                ),

                if (_connection != PrinterConnection.driver)
                  CheckboxListTile(
                    value: _drawer,
                    onChanged: (v) => setState(() => _drawer = v ?? false),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text(
                      'Open the cash drawer on each receipt',
                      style: TextStyle(fontSize: 13),
                    ),
                    subtitle: Text(
                      "Only works for a drawer wired to the printer's RJ11 port.",
                      style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                    ),
                  ),

                if (_message != null) ...[
                  const SizedBox(height: AppTokens.s2),
                  Text(
                    _message!,
                    style: TextStyle(
                      fontSize: 12,
                      color: _messageIsError ? scheme.error : scheme.primary,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: _testing ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _testing
              ? null
              : () async {
                  final printers = await _printers ?? const <Printer>[];
                  await _test(printers);
                },
          child: Text(_testing ? 'Printing…' : 'Test print'),
        ),
        FilledButton(
          onPressed: _testing
              ? null
              : () async {
                  final printers = await _printers ?? const <Printer>[];
                  await _save(printers);
                  if (context.mounted) Navigator.pop(context);
                },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
