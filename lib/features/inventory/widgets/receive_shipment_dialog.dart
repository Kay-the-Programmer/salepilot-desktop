import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/models/product.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';
import '../../../shared/app_ui.dart';

/// Receive an inbound shipment — typically multiple cartons of the same SKU.
///
/// Wraps a stock adjustment with a familiar "case quantity" mental model:
/// instead of asking the cashier to compute `cartons × units`, they enter
/// both and we do the math. Submitting calls the offline-first
/// `receiveShipment` pipeline:
///   - local stock updated immediately
///   - PATCH queued with the amount that arrived (its key makes a retry safe)
///   - audit log entry recorded
class ReceiveShipmentDialog extends ConsumerStatefulWidget {
  const ReceiveShipmentDialog({
    super.key,
    required this.product,
    required this.settings,
  });

  final Product product;
  final StoreSettings settings;

  static Future<void> show(
    BuildContext context, {
    required Product product,
    required StoreSettings settings,
  }) {
    return showDialog(
      context: context,
      builder: (_) => ReceiveShipmentDialog(
        product: product,
        settings: settings,
      ),
    );
  }

  @override
  ConsumerState<ReceiveShipmentDialog> createState() =>
      _ReceiveShipmentDialogState();
}

class _ReceiveShipmentDialogState
    extends ConsumerState<ReceiveShipmentDialog> {
  late final TextEditingController _cartonsCtrl;
  late final TextEditingController _unitsPerCartonCtrl;
  late final TextEditingController _cartonCostCtrl;
  late final TextEditingController _noteCtrl;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _cartonsCtrl = TextEditingController();
    // Pre-fill from the product's saved box config so the cashier doesn't
    // have to retype the box size every shipment. Falls back to "1" when
    // the product hasn't been configured.
    final savedUnits = widget.product.unitsPerBox;
    _unitsPerCartonCtrl = TextEditingController(
      text: (savedUnits != null && savedUnits > 0)
          ? savedUnits.toString()
          : '1',
    );
    final savedCost = widget.product.boxCost;
    _cartonCostCtrl = TextEditingController(
      text: (savedCost != null && savedCost > 0)
          ? (savedCost == savedCost.truncateToDouble()
              ? savedCost.toStringAsFixed(0)
              : savedCost.toString())
          : '',
    );
    _noteCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _cartonsCtrl.dispose();
    _unitsPerCartonCtrl.dispose();
    _cartonCostCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  int get _cartons => int.tryParse(_cartonsCtrl.text.trim()) ?? 0;
  double get _unitsPerCarton =>
      double.tryParse(_unitsPerCartonCtrl.text.trim()) ?? 0;
  double get _cartonCost =>
      double.tryParse(_cartonCostCtrl.text.trim()) ?? 0;
  double get _totalUnits => _cartons * _unitsPerCarton;
  double get _unitCost => _unitsPerCarton > 0 ? _cartonCost / _unitsPerCarton : 0;
  double get _newStock => widget.product.stock + _totalUnits;

  bool get _canSubmit => _cartons > 0 && _unitsPerCarton > 0 && !_busy;

  Future<void> _submit() async {
    // One click, one write. The flag below is only read when this dialog
    // rebuilds, a frame later, so a double-click still reaches this
    // callback twice. Checking it here is what actually stops it.
    if (_busy) return;
    if (!_canSubmit) return;
    setState(() => _busy = true);
    try {
      // Single call persists the box config + applies the stock increment.
      // Both flow through the regular offline-first sync pipeline.
      await ref.read(productsRepositoryProvider).receiveShipment(
            product: widget.product,
            boxesReceived: _cartons,
            unitsPerBox: _unitsPerCarton.toInt(),
            boxCost: _cartonCost > 0 ? _cartonCost : null,
            note: _noteCtrl.text.trim().isEmpty
                ? null
                : _noteCtrl.text.trim(),
          );
      ref.read(syncEngineProvider).drain();

      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Received ${_fmt(_totalUnits)} items '
              '($_cartons carton${_cartons == 1 ? '' : 's'}) of '
              '"${widget.product.name}"',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to receive shipment: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _fmt(double v) {
    if (v == v.truncateToDouble()) return v.toStringAsFixed(0);
    return v.toStringAsFixed(1);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(scheme),
            // Scrolls on a short window, so Receive stays in reach.
            Flexible(
              child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppTokens.s6, AppTokens.s2, AppTokens.s6, AppTokens.s2,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  StockNow(
                    sku: widget.product.sku,
                    quantity: '${_fmt(widget.product.stock)}${widget.product.isWeighed ? ' kg' : ''}',
                    empty: widget.product.stock <= 0,
                  ),
                  const SizedBox(height: AppTokens.s4),
                  const SectionLabel('How much arrived'),
                  const SizedBox(height: AppTokens.s2),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _numberField(
                          label: 'Cartons received',
                          controller: _cartonsCtrl,
                          allowDecimal: false,
                          hint: 'e.g. 4',
                        ),
                      ),
                      const SizedBox(width: AppTokens.s2),
                      Padding(
                        padding: const EdgeInsets.only(top: 28),
                        child: Icon(
                          Symbols.close_rounded,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: AppTokens.s2),
                      Expanded(
                        child: _numberField(
                          label: 'Units per carton',
                          controller: _unitsPerCartonCtrl,
                          allowDecimal: true,
                          hint: 'e.g. 24',
                        ),
                      ),
                      const SizedBox(width: AppTokens.s2),
                      Padding(
                        padding: const EdgeInsets.only(top: 28),
                        child: Icon(
                          Symbols.drag_handle_rounded,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: AppTokens.s2),
                      Expanded(
                        child: _resultField(
                          scheme,
                          label: 'Total added',
                          value: _totalUnits > 0 ? _fmt(_totalUnits) : '—',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppTokens.s4),
                  const SectionLabel('What it cost (optional)'),
                  const SizedBox(height: AppTokens.s2),
                  Row(
                    children: [
                      Expanded(
                        child: _numberField(
                          label: 'Carton price',
                          controller: _cartonCostCtrl,
                          allowDecimal: true,
                          hint: '0.00',
                          prefixText: widget.settings.currencySymbol,
                        ),
                      ),
                      const SizedBox(width: AppTokens.s2),
                      Expanded(
                        child: _resultField(
                          scheme,
                          label: 'Cost of one',
                          value: _unitCost > 0
                              ? formatCurrency(_unitCost, widget.settings)
                              : '—',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppTokens.s4),
                  const SectionLabel('Note (optional)'),
                  const SizedBox(height: AppTokens.s2),
                  TextField(
                    controller: _noteCtrl,
                    maxLines: 2,
                    minLines: 1,
                    decoration: const InputDecoration(
                      hintText: 'Order number, supplier',
                    ),
                  ),
                  if (_totalUnits > 0) ...[
                    const SizedBox(height: AppTokens.s4),
                    ResultNote(
                      'Stock will go from ${_fmt(widget.product.stock)} to ${_fmt(_newStock)} (+${_fmt(_totalUnits)})',
                      positive: true,
                    ),
                  ],
                ],
              ),
              ),
            ),
            _footer(scheme),
          ],
        ),
      ),
    );
  }

  Widget _header(ColorScheme scheme) => DialogHeader(
        title: 'Receive stock',
        subtitle: widget.product.name,
        onClose: _busy ? () {} : null,
      );





  Widget _numberField({
    required String label,
    required TextEditingController controller,
    required bool allowDecimal,
    required String hint,
    String? prefixText,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          keyboardType: TextInputType.numberWithOptions(decimal: allowDecimal),
          inputFormatters: [
            FilteringTextInputFormatter.allow(
              allowDecimal ? RegExp(r'[0-9.]') : RegExp(r'[0-9]'),
            ),
          ],
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
          decoration: InputDecoration(
            hintText: hint,
            prefixText: prefixText,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 12,
            ),
          ),
          onChanged: (_) => setState(() {}),
        ),
      ],
    );
  }

  Widget _resultField(
    ColorScheme scheme, {
    required String label,
    required String value,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
          ),
        ),
        const SizedBox(height: 4),
        Container(
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          ),
          child: Text(
            value,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
              color: value == '—' ? scheme.onSurfaceVariant : scheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }



  Widget _footer(ColorScheme scheme) {
    return DialogFooter(
      note: DialogFooter.offlineNote,
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _canSubmit ? _submit : null,
          child: _busy ? const BusyDot() : const Text('Receive stock'),
        ),
      ],
    );
  }
}
