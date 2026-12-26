import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/models/product.dart';
import '../../../data/models/store_settings.dart';
import '../../../data/repositories/products_repository.dart' show receivingStockReason;
import '../../../shared/currency.dart';
import '../../../shared/app_ui.dart';

enum _AdjustmentMode { set, delta }

/// Why stock moved, by the words the server and the books know each one by.
///
/// The same values as the web and phone sheets. The books file on the exact
/// word: own use is the owner's drawings, damage and theft are losses.
/// [sign] is the way the stock goes, or 0 when either way makes sense.
const _reasons = <({String value, String label, int sign})>[
  (value: receivingStockReason, label: 'Delivery', sign: 1),
  (value: 'Return', label: 'Customer return', sign: 1),
  (value: 'Damaged Goods', label: 'Damaged or expired', sign: -1),
  (value: 'Theft', label: 'Stolen or missing', sign: -1),
  (value: 'Personal Use', label: 'Own use', sign: -1),
  (value: 'Other', label: 'Something else', sign: 0),
];

class StockAdjustmentDialog extends ConsumerStatefulWidget {
  const StockAdjustmentDialog({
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
      builder: (_) => StockAdjustmentDialog(
        product: product,
        settings: settings,
      ),
    );
  }

  @override
  ConsumerState<StockAdjustmentDialog> createState() =>
      _StockAdjustmentDialogState();
}

class _StockAdjustmentDialogState extends ConsumerState<StockAdjustmentDialog> {
  late final TextEditingController _valueCtrl;
  _AdjustmentMode _mode = _AdjustmentMode.set;
  /// Nothing until one is chosen: they land in different places in the books.
  String? _reason;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _valueCtrl = TextEditingController();
    _fill(widget.product.stock);
  }

  @override
  void dispose() {
    _valueCtrl.dispose();
    super.dispose();
  }

  /// Puts a number in the box, selected, so typing replaces it. It used to
  /// open as "4.0" with the cursor at the end, and typing 5 made it 4.05.
  void _fill(double value) {
    final text = value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toString();
    _valueCtrl.value = TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: 0, extentOffset: text.length),
    );
  }

  String _qty(double value) =>
      '${formatQuantity(value, isWeighed: widget.product.isWeighed)}${widget.product.isWeighed ? ' kg' : ''}';

  /// Computes the resulting absolute stock based on the selected mode + value.
  /// Returns null if the input is invalid (negative result or unparsable).
  double? _computeNewStock() {
    final raw = _valueCtrl.text.trim();
    final parsed = double.tryParse(raw);
    if (parsed == null) return null;
    switch (_mode) {
      case _AdjustmentMode.set:
        if (parsed < 0) return null;
        return parsed;
      case _AdjustmentMode.delta:
        // The reason knows which way stock went, so "own use, 3" takes 3 away
        // without anybody typing a minus.
        final sign = _reasons.where((r) => r.value == _reason).firstOrNull?.sign ?? 0;
        final next = widget.product.stock + (sign == 0 ? parsed : parsed.abs() * sign);
        if (next < 0) return null;
        return next;
    }
  }

  Future<void> _submit() async {
    // One click, one write. The flag below is only read when this dialog
    // rebuilds, a frame later, so a double-click still reaches this
    // callback twice. Checking it here is what actually stops it.
    if (_busy) return;
    final newStock = _computeNewStock();
    if (newStock == null || (_mode == _AdjustmentMode.delta && _reason == null)) return;
    setState(() => _busy = true);
    try {
      final repo = ref.read(productsRepositoryProvider);
      final added = newStock - widget.product.stock;
      if (_mode == _AdjustmentMode.delta && _reason == receivingStockReason) {
        // Goods bought, so booked as a delivery like Receive stock.
        await repo.receiveStock(productId: widget.product.id, added: added);
      } else {
        await repo.adjustStock(
          productId: widget.product.id,
          newAbsoluteStock: newStock,
          // For "Set" mode we always use "Stock Count" so the backend
          // treats the value as absolute. For delta mode, use the user's
          // chosen reason (mapped to absolute server-side by the repo).
          reason: _mode == _AdjustmentMode.set ? 'Stock Count' : _reason!,
        );
      }
      // Best-effort immediate push.
      ref.read(syncEngineProvider).drain();
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to adjust stock: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final newStock = _computeNewStock();
    final canSubmit = newStock != null && !_busy && newStock != widget.product.stock &&
        (_mode == _AdjustmentMode.set || _reason != null);
    final delta = newStock == null ? null : newStock - widget.product.stock;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(scheme),
            Flexible(
              child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppTokens.s6, AppTokens.s2, AppTokens.s6, AppTokens.s2,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Current stock snapshot
                  StockNow(
                    sku: widget.product.sku,
                    quantity: _qty(widget.product.stock),
                    empty: widget.product.stock <= 0,
                  ),
                  const SizedBox(height: AppTokens.s4),
                  _modeToggle(scheme),
                  const SizedBox(height: AppTokens.s4),
                  // Value input
                  SectionLabel(_mode == _AdjustmentMode.set ? 'How many are there?' : 'Add or take away'),
                  const SizedBox(height: AppTokens.s2),
                  _valueInput(scheme),
                  // Preview of resulting stock
                  if (delta != null && delta != 0) ...[
                    const SizedBox(height: AppTokens.s3),
                    ResultNote(
                      'Stock will be ${_qty(newStock!)} (${delta > 0 ? '+' : ''}${_qty(delta)})',
                      positive: delta > 0,
                    ),
                  ],
                  // Reason picker (only in delta mode — for "set" mode we
                  // always use "Stock Count" since it's a recount).
                  if (_mode == _AdjustmentMode.delta) ...[
                    const SizedBox(height: AppTokens.s4),
                    const SectionLabel('Why?'),
                    const SizedBox(height: AppTokens.s2),
                    _reasonChips(scheme),
                  ],
                ],
              ),
              ),
            ),
            _footer(scheme, canSubmit),
          ],
        ),
      ),
    );
  }

  Widget _header(ColorScheme scheme) => DialogHeader(
        title: 'Adjust stock',
        subtitle: widget.product.name,
        onClose: _busy ? () {} : null,
      );





  Widget _modeToggle(ColorScheme scheme) {
    return SegmentedButton<_AdjustmentMode>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(
          value: _AdjustmentMode.set,
          label: Text('Set the count'),
        ),
        ButtonSegment(
          value: _AdjustmentMode.delta,
          label: Text('Add or take away'),
        ),
      ],
      selected: {_mode},
      onSelectionChanged: (set) {
        setState(() {
          _mode = set.first;
          // Reset the field value when switching modes for a clean UX.
          if (_mode == _AdjustmentMode.set) {
            _fill(widget.product.stock);
          } else {
            _valueCtrl.clear();
          }
        });
      },
    );
  }

  Widget _valueInput(ColorScheme scheme) {
    final isDelta = _mode == _AdjustmentMode.delta;
    return Row(
      children: [
        if (isDelta) ...[
          _stepperBtn(scheme, Symbols.remove_rounded, () {
            final current = double.tryParse(_valueCtrl.text) ?? 0;
            _fill(current - 1);
            setState(() {});
          }),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: TextField(
            controller: _valueCtrl,
            keyboardType: TextInputType.numberWithOptions(
              signed: isDelta,
              decimal: true,
            ),
            inputFormatters: [
              FilteringTextInputFormatter.allow(
                isDelta ? RegExp(r'[-0-9.]') : RegExp(r'[0-9.]'),
              ),
            ],
            autofocus: true,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
            ),
            decoration: InputDecoration(
              hintText: isDelta ? '0' : '0',
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
        ),
        if (isDelta) ...[
          const SizedBox(width: 8),
          _stepperBtn(scheme, Symbols.add_rounded, () {
            final current = double.tryParse(_valueCtrl.text) ?? 0;
            _fill(current + 1);
            setState(() {});
          }),
        ],
      ],
    );
  }

  Widget _stepperBtn(ColorScheme scheme, IconData icon, VoidCallback onTap) => IconButton.filledTonal(
        icon: Icon(icon),
        iconSize: 22,
        style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
        tooltip: icon == Symbols.add_rounded ? 'One more' : 'One less',
        onPressed: onTap,
      );



  Widget _reasonChips(ColorScheme scheme) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final r in _reasons)
            ChoiceChip(
              label: Text(r.label),
              selected: _reason == r.value,
              onSelected: (_) => setState(() => _reason = r.value),
            ),
        ],
      );

  Widget _footer(ColorScheme scheme, bool canSubmit) {
    return DialogFooter(
      note: DialogFooter.offlineNote,
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: canSubmit ? _submit : null,
          child: _busy ? const BusyDot() : const Text('Save'),
        ),
      ],
    );
  }
}
