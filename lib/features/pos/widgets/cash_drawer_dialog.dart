import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app_providers.dart';
import '../../../core/escpos.dart';
import '../../../core/theme.dart';
import '../../../data/api/api_client.dart';
import '../../../data/models/cash_session.dart';
import '../../../data/models/store_settings.dart';
import '../../../data/repositories/overrides_repository.dart';
import '../../../data/repositories/till_repository.dart';
import '../../../shared/currency.dart';
import '../../auth/auth_controller.dart';
import 'manager_override_dialog.dart';
import '../../../shared/app_ui.dart';

/// The cash drawer, as a shift. Same steps, words and order as the web's
/// `CashDrawerModal.tsx` and the phone's till sheet:
///
///   closed   → "Cash in the drawer to start (float)" → Open till
///   open     → Money in or out · Open drawer (no sale) · Close till
///   counting → count by note (or "Type the total instead") → Submit count
///   result   → Drawer balanced / Over / Short, and the figures behind it
///
/// The cashier counts before being told what the drawer should hold: the
/// open view never shows an expected figure.
class CashDrawerDialog extends ConsumerStatefulWidget {
  const CashDrawerDialog({super.key, required this.settings, this.startOfDay = false});

  final StoreSettings settings;
  final bool startOfDay;

  static Future<void> show(BuildContext context, StoreSettings settings, {bool startOfDay = false}) =>
      showDialog<void>(
        context: context,
        barrierDismissible: !startOfDay,
        builder: (_) => CashDrawerDialog(settings: settings, startOfDay: startOfDay),
      );

  /// Offers the till at the start of the day, once: when no till is open and
  /// "Not now" was not chosen today. Mirrors the web's `useTillDesk`.
  static Future<void> offerAtStartOfDay(BuildContext context, WidgetRef ref, StoreSettings settings) async {
    final storeId = ref.read(authStateProvider).session?.user.currentStoreId;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(notNowKey(storeId)) == dayStamp(DateTime.now())) return;
    final open = await ref.read(tillOpenProvider.future);
    if (open != false || !context.mounted) return;
    await show(context, settings, startOfDay: true);
  }

  @override
  ConsumerState<CashDrawerDialog> createState() => _CashDrawerDialogState();
}

enum _View { loading, closed, open, counting, result }

class _CashDrawerDialogState extends ConsumerState<CashDrawerDialog> {
  _View _view = _View.loading;
  CashSession? _session;
  bool _busy = false;
  bool _opened = false;
  String? _error;
  double? _lastFloat;

  final _float = TextEditingController();
  final _counted = TextEditingController();
  final _notes = TextEditingController();
  final _moveAmount = TextEditingController();
  final _moveReason = TextEditingController();
  String _moveType = 'pay_out';
  bool _byNote = true;
  final Map<double, int> _noteCounts = {};

  TillRepository get _repo => ref.read(tillRepositoryProvider);
  String _money(double v) => formatCurrency(v, widget.settings);
  List<double> get _denoms => denominationsFor(widget.settings.currencyCode);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_float, _counted, _notes, _moveAmount, _moveReason]) {
      c.dispose();
    }
    super.dispose();
  }

  String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  double? _amount(String raw) {
    final n = double.tryParse(raw.trim());
    return n != null && n >= 0 ? n : null;
  }

  Future<void> _load() async {
    setState(() {
      _view = _View.loading;
      _error = null;
    });
    try {
      final current = await _repo.current();
      if (!mounted) return;
      setState(() {
        _session = current;
        _view = current == null ? _View.closed : _View.open;
      });
      if (current == null) {
        _repo.lastFloat().then((f) {
          if (!mounted || f == null) return;
          setState(() {
            _lastFloat = f;
            if (_float.text.isEmpty) _float.text = _plain(f);
          });
        }).catchError((_) {});
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load the till.';
        _view = _View.closed;
      });
    }
  }

  Future<void> _run(Future<void> Function() fn) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await fn();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _approval(Object error) async {
    final needed = overrideRequestFrom(error);
    if (needed == null || !mounted) return null;
    final granted = await showManagerOverrideDialog(
      context,
      action: needed.action,
      amount: needed.amount,
      amountLabel: _money(needed.amount),
    );
    return granted?.id;
  }

  void _doOpen() => _run(() async {
        final value = _amount(_float.text);
        if (value == null) throw Exception('Enter the float you are starting with.');
        final s = await _repo.open(value);
        _opened = true;
        ref.invalidate(tillOpenProvider);
        if (!mounted) return;
        if (widget.startOfDay) {
          Navigator.of(context).pop();
          return;
        }
        setState(() {
          _session = s;
          _view = _View.open;
        });
      });

  void _doMovement({String? overrideId}) => _run(() async {
        final s = _session;
        if (s == null) return;
        final value = _amount(_moveAmount.text);
        if (value == null || value <= 0) throw Exception('Enter an amount greater than zero.');
        final reason = _moveReason.text.trim();
        if (reason.isEmpty) throw Exception('Say what the money was for.');
        try {
          final movements = await _repo.addMovement(s.id,
              type: _moveType, amount: value, reason: reason, overrideId: overrideId);
          if (!mounted) return;
          setState(() => _session = s.withMovements(movements));
          _moveAmount.clear();
          _moveReason.clear();
        } catch (e) {
          if (overrideRequestFrom(e) == null) rethrow;
          _busy = false;
          final id = await _approval(e);
          if (id != null) _doMovement(overrideId: id);
        }
      });

  void _openDrawer({String? overrideId}) => _run(() async {
        final s = _session;
        if (s == null) throw Exception('Open a till first.');
        try {
          await _repo.recordNoSale(s.id,
              reason: _moveReason.text.trim().isEmpty ? null : _moveReason.text.trim(),
              overrideId: overrideId);
        } catch (e) {
          if (overrideRequestFrom(e) == null) rethrow;
          _busy = false;
          final id = await _approval(e);
          if (id != null) _openDrawer(overrideId: id);
          return;
        }
        try {
          await ref.read(receiptPrinterProvider).printBytes(EscPosBuilder().init().openDrawer().build());
        } catch (_) {
          _error = 'Recorded, but no printer is connected to open the drawer.';
        }
        final fresh = await _repo.current();
        if (mounted && fresh != null) setState(() => _session = fresh);
      });

  void _doClose() => _run(() async {
        final s = _session;
        if (s == null) return;
        final double? value = _byNote ? noteTotal(_denoms, _noteCounts) : _amount(_counted.text);
        if (value == null) throw Exception('Count the drawer and enter the total.');
        if (_byNote && !_noteCounts.values.any((n) => n > 0)) {
          throw Exception('Enter how many of each note and coin are in the drawer.');
        }
        final closed = await _repo.close(s.id, value,
            notes: _notes.text.trim().isEmpty ? null : _notes.text.trim());
        if (!mounted) return;
        ref.invalidate(tillOpenProvider);
        setState(() {
          _session = closed;
          _view = _View.result;
        });
      });

  Future<void> _notNow() async {
    if (widget.startOfDay && !_opened) {
      final storeId = ref.read(authStateProvider).session?.user.currentStoreId;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(notNowKey(storeId), dayStamp(DateTime.now()));
    }
    if (mounted) Navigator.of(context).pop();
  }

  String get _title => switch (_view) {
        _View.closed => 'Open till',
        _View.counting => 'Close till',
        _View.result => 'Till closed',
        _ => 'Till',
      };

  Widget _label(String text) => Padding(padding: const EdgeInsets.only(bottom: 6), child: SectionLabel(text));

  Widget _row(String label, String value, {bool muted = false}) {
    final scheme = Theme.of(context).colorScheme;
    final color = muted ? scheme.onSurfaceVariant : scheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(child: Text(label, style: TextStyle(color: color))),
        Text(value, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Row(children: [
        Expanded(child: Text(_title)),
        IconButton(
          tooltip: 'Close',
          onPressed: _busy ? null : _notNow,
          icon: const Icon(Symbols.close_rounded),
        ),
      ]),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _body(scheme),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_error!, style: TextStyle(color: scheme.error)),
                ),
            ],
          ),
        ),
      ),
      actions: _actions(),
    );
  }

  Widget _body(ColorScheme scheme) {
    final s = _session;
    switch (_view) {
      case _View.loading:
        return Text('Loading the till…', style: TextStyle(color: scheme.onSurfaceVariant));
      case _View.closed:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            widget.startOfDay
                ? "The till isn't open yet. Sales rung up without an open till don't appear in the end-of-day cash report."
                : 'Count the money you are starting with and enter it below. Everything sold, refunded and paid out from now until you close is measured against it.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: AppTokens.s3),
          _label('Cash in the drawer now'),
          TextField(
            controller: _float,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(hintText: '0.00', prefixText: '${widget.settings.currencySymbol} '),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _doOpen(),
          ),
          if (_lastFloat != null && _float.text == _plain(_lastFloat!))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Same as last time. Change it if today is different.',
                  style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
            ),
        ]);
      case _View.counting:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            '${_byNote ? 'Count how many of each note and coin are in the drawer. The total adds itself up.' : 'Count everything in the drawer, notes and coins, and enter the total.'}'
            ' You will see how it compares once you submit.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: AppTokens.s3),
          if (_byNote) ...[
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final d in _denoms)
                Container(
                  width: 206,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    border: Border.all(color: scheme.outlineVariant),
                    borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  ),
                  child: Row(children: [
                    SizedBox(width: 72, child: Text(_money(d), style: const TextStyle(fontWeight: FontWeight.w600))),
                    const Text('×'),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        textAlign: TextAlign.center,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(hintText: '0', isDense: true, border: InputBorder.none),
                        onChanged: (v) => setState(() => _noteCounts[d] = int.tryParse(v) ?? 0),
                      ),
                    ),
                  ]),
                ),
            ]),
            const SizedBox(height: AppTokens.s3),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              ),
              child: Row(children: [
                Expanded(child: _label('Counted')),
                Text(_money(noteTotal(_denoms, _noteCounts)),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ]),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _byNote = false),
                child: const Text('Type the total instead'),
              ),
            ),
          ] else ...[
            _label('Counted total'),
            TextField(
              controller: _counted,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(hintText: '0.00', prefixText: '${widget.settings.currencySymbol} '),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _byNote = true),
                child: const Text('Count by note instead'),
              ),
            ),
          ],
          const SizedBox(height: AppTokens.s2),
          _label('Notes (optional)'),
          TextField(controller: _notes, decoration: const InputDecoration(hintText: 'Anything worth explaining')),
        ]);
      case _View.result:
        if (s == null) return const SizedBox.shrink();
        final v = varianceLabel(s.variance);
        final color = v.balanced ? StatusChip.readable(AppTokens.brandSuccess, scheme.brightness) : scheme.error;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
            ),
            child: Column(children: [
              _label(v.label),
              Text(_money((s.variance ?? 0).abs()),
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: color)),
            ]),
          ),
          const SizedBox(height: AppTokens.s2),
          _row('Counted', _money(s.countedCash ?? 0)),
          _row('Expected', _money(s.expectedCash ?? 0)),
          _row('Opening float', _money(s.openingFloat)),
          for (final t in s.tenders) _row('${t.method} (${t.count})', _money(t.amount), muted: true),
          _row('Sales', '${s.sales}', muted: true),
          _row('Returns', '${s.returns}', muted: true),
          if (s.noSaleOpens > 0) _row('Drawer opened, no sale', '${s.noSaleOpens}', muted: true),
        ]);
      case _View.open:
        if (s == null) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _row('Opened by', s.openedBy, muted: true),
          _row('Opening float', _money(s.openingFloat)),
          _row('Sales rung up', '${s.sales}', muted: true),
          _row('Returns', '${s.returns}', muted: true),
          const SizedBox(height: AppTokens.s3),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(color: scheme.outlineVariant),
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const SectionLabel('Money in or out'),
              const SizedBox(height: AppTokens.s2),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'pay_out', label: Text('Paid out')),
                  ButtonSegment(value: 'pay_in', label: Text('Paid in')),
                ],
                selected: {_moveType},
                onSelectionChanged: (v) => setState(() => _moveType = v.first),
              ),
              const SizedBox(height: AppTokens.s2),
              TextField(
                controller: _moveAmount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(hintText: 'Amount'),
              ),
              const SizedBox(height: AppTokens.s2),
              TextField(controller: _moveReason, decoration: const InputDecoration(hintText: 'What was it for?')),
              const SizedBox(height: AppTokens.s2),
              FilledButton.tonal(onPressed: _busy ? null : () => _doMovement(), child: const Text('Record')),
              for (final m in s.movements)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(children: [
                    Expanded(
                      child: Text('${m.isNoSale ? '◦' : m.isPayIn ? '+' : '−'} ${m.reason}',
                          overflow: TextOverflow.ellipsis, style: TextStyle(color: scheme.onSurfaceVariant)),
                    ),
                    Text(m.isNoSale ? 'opened' : _money(m.amount),
                        style: TextStyle(fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: AppTokens.s2),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy ? null : () => _openDrawer(),
              icon: const Icon(Symbols.lock_open_rounded),
              label: const Text('Open the drawer without a sale'),
            ),
          ),
        ]);
    }
  }

  List<Widget> _actions() {
    Widget primary(String label, VoidCallback onPressed) =>
        FilledButton(onPressed: _busy ? null : onPressed, child: Text(label));
    Widget quiet(String label, VoidCallback onPressed) =>
        TextButton(onPressed: _busy ? null : onPressed, child: Text(label));
    return switch (_view) {
      _View.closed => [
          quiet(widget.startOfDay ? 'Not now' : 'Cancel', _notNow),
          primary(_busy ? 'Opening…' : 'Open till', _doOpen),
        ],
      _View.open => [
          quiet('Done', () => Navigator.of(context).pop()),
          primary('Close till', () => setState(() {
                _error = null;
                _view = _View.counting;
              })),
        ],
      _View.counting => [
          quiet('Back', () => setState(() {
                _error = null;
                _view = _View.open;
              })),
          primary(_busy ? 'Closing…' : 'Submit count', _doClose),
        ],
      _View.result => [primary('Done', () => Navigator.of(context).pop())],
      _View.loading => const [],
    };
  }
}
