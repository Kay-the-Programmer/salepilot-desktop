/// Stock change sheet: what happened, how many, and what that leaves. The same
/// file in both Flutter apps, and the web's `StockAdjustmentModal.tsx`.
///
/// A delivery is still open, type, Save. Taking stock out asks why first,
/// because damage, theft and own use land in different places in the books.
library;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/stock/cost_entry.dart';
import '../../../core/stock/product_checks.dart';
import 'cost_forms.dart' show failText;
import 'sheet_parts.dart';
import 'stock_desk.dart';

/// What was saved, for the line shown once the sheet has closed.
typedef StockMoved = ({double stock, bool offline});

class StockForm extends StatefulWidget {
  const StockForm({
    super.key,
    required this.item,
    required this.desk,
    required this.onChangeCost,
    required this.onDone,
    this.direction = StockDirection.inward,
  });

  final CheckItem item;
  final StockDesk desk;
  final StockDirection direction;

  /// Opens the cost editor over this sheet, and answers with the product as it
  /// is afterwards.
  final Future<CheckItem?> Function(CheckItem item) onChangeCost;
  final void Function(StockMoved moved) onDone;

  @override
  State<StockForm> createState() => _StockFormState();
}

class _StockFormState extends State<StockForm> with CheckGate {
  late var _item = widget.item;
  late var _direction = widget.direction;
  late String? _reason = _firstReason(widget.direction);
  late final _per = TextEditingController(
    text: _item.perCrate > 1 ? plainNumber(_item.perCrate) : '',
  );
  final _amount = TextEditingController();
  final _crates = TextEditingController();
  final _why = TextEditingController();
  final _note = TextEditingController();
  final _amountFocus = FocusNode();
  bool _byCrate = false;
  List<OpenOrder> _orders = const [];
  OpenOrder? _order;
  bool _orderChosen = false;
  bool _saving = false;
  String? _error;

  static String? _firstReason(StockDirection d) => switch (d) {
    StockDirection.inward => reasonDelivery,
    StockDirection.count => reasonCount,
    StockDirection.outward => null,
  };

  bool get _kg => _item.kg;
  double get _have => roundCount(_item.stock, kg: _kg);
  bool get _receiving => _reason == reasonDelivery;
  bool get _crated => _receiving && _byCrate && !_kg;
  String _show(num n) => countText(n, kg: _kg);

  /// Null until a usable number has been typed.
  double? get _quantity {
    final double typed;
    if (_crated) {
      typed = readNumber(_crates.text) * readNumber(_per.text);
    } else {
      if (!_amount.text.contains(RegExp(r'\d'))) return null;
      typed = readNumber(_amount.text);
    }
    if (typed <= 0 && _direction != StockDirection.count) return null;
    return roundCount(typed, kg: _kg);
  }

  @override
  void initState() {
    super.initState();
    _loadOrders();
  }

  Future<void> _loadOrders() async {
    try {
      final orders = await widget.desk.openOrders(_item.id);
      if (!mounted) return;
      setState(() {
        _orders = orders;
        // One open order for this product is almost certainly what arrived.
        if (orders.length == 1 && !_orderChosen) _order = orders.single;
      });
    } catch (_) {
      // Offline, or not allowed to see orders: a delivery without one.
    }
  }

  @override
  void dispose() {
    for (final c in [_per, _amount, _crates, _why, _note]) {
      c.dispose();
    }
    _amountFocus.dispose();
    super.dispose();
  }

  @override
  List<Check> get checks {
    final quantity = _quantity;
    if (quantity == null) return const [];
    return checkStockMove(
      item: _item,
      direction: _direction,
      reason: _reason ?? '',
      quantity: quantity,
      money: widget.desk.money,
      byCrate: _crated,
      outstanding: _receiving ? _order?.outstanding : null,
    );
  }

  void _change(VoidCallback fn) => setState(() {
    fn();
    _error = null;
  });

  void _pick(StockDirection d) {
    _change(() {
      _direction = d;
      _reason = _firstReason(d);
      _amount.clear();
      _byCrate = false;
    });
    _amountFocus.requestFocus();
  }

  void _fix(CheckFix fix) {
    switch (fix.kind) {
      case FixKind.quantity:
        _change(() {
          _byCrate = false;
          _amount.text = plainNumber(fix.value);
        });
      case FixKind.crates:
        _change(() {
          _byCrate = true;
          _crates.text = plainNumber(fix.value);
        });
      case FixKind.countInstead:
        _pick(StockDirection.count);
      case FixKind.deliveryInstead:
        _pick(StockDirection.inward);
      case FixKind.unlink:
        _change(() {
          _order = null;
          _orderChosen = true;
        });
      case FixKind.cost:
        _changeCost();
      default:
    }
  }

  Future<void> _changeCost() async {
    final after = await widget.onChangeCost(_item);
    if (after == null || !mounted) return;
    _change(() {
      _item = after;
      if (_per.text.isEmpty && after.perCrate > 1) {
        _per.text = plainNumber(after.perCrate);
      }
    });
  }

  /// What still has to be filled in, said on the button itself.
  String? get _missing => _reason == null
      ? 'Choose what happened'
      : _reason == reasonOther && _why.text.trim().isEmpty
      ? 'Say why'
      : _quantity == null
      ? (_direction == StockDirection.count
            ? 'Type what you counted'
            : 'Type how many')
      : null;

  Future<void> _save() async {
    if (_saving || _missing != null || !passChecks()) return;
    final quantity = _quantity!;
    final custom = _why.text.trim();
    // The server reads these two words as "this is the new total".
    final reserved = RegExp(
      r'^(stock count|quick adjustment)$',
      caseSensitive: false,
    );
    final reason = _reason != reasonOther
        ? _reason!
        : reserved.hasMatch(custom)
        ? 'Other: $custom'
        : custom;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final desk = widget.desk, order = _receiving ? _order : null;
      var offline = false;
      if (_direction == StockDirection.count) {
        offline = await desk.count(_item, quantity);
      } else if (order != null) {
        await desk.receiveOrder(order, _item, quantity);
      } else {
        final note = _note.text.trim();
        offline = await desk.move(
          _item,
          _direction == StockDirection.outward ? -quantity : quantity,
          reason,
          note: note.isEmpty ? null : note,
        );
      }
      desk.refresh();
      if (mounted) widget.onDone((stock: _after(quantity), offline: offline));
    } catch (e) {
      if (mounted) setState(() => _error = failText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  double _after(double? quantity) => stockAfter(
    current: _have,
    quantity: quantity,
    direction: _direction,
    kg: _kg,
  );

  void _step(int by) {
    final next = readNumber(_amount.text) + by;
    _change(() => _amount.text = plainNumber(next < 0 ? 0 : next));
  }

  String _outcome(double quantity) {
    final money = widget.desk.money, cost = _item.cost;
    final after = _after(quantity);
    if (_direction == StockDirection.count) {
      return after == _have
          ? 'That matches the app. Nothing is missing.'
          : 'Your stock goes from ${_show(_have)} to ${_show(after)}.';
    }
    return [
      'You had ${_show(_have)}. Now you will have ${_show(after)}.',
      if (_receiving && cost > 0) 'These cost ${money(cost * quantity)}.',
      if (_direction == StockDirection.outward && cost > 0)
        'That is ${money(cost * quantity)} of stock.',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) {
    watchChecks();
    final theme = Theme.of(context);
    final quantity = _quantity, missing = _missing;
    final count = _direction == StockDirection.count;
    final out = _direction == StockDirection.outward;
    final blocked =
        out && (quantity ?? 0) > (_have < 0 ? 0 : _have); // said by the check
    return SheetFrame(
      title: _item.name,
      subtitle: 'The app says you have ${_show(_have)}',
      busy: _saving,
      action:
          missing ??
          saveLabel(
            checksWaiting,
            count
                ? 'Set stock to ${_show(quantity!)}'
                : '${out ? 'Take out' : 'Add'} ${_show(quantity!)}',
          ),
      onAction: missing == null ? _save : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              for (final (d, label, icon) in const [
                (
                  StockDirection.inward,
                  'Came in',
                  Symbols.move_to_inbox_rounded,
                ),
                (StockDirection.outward, 'Went out', Symbols.outbox_rounded),
                (
                  StockDirection.count,
                  'I counted it',
                  Symbols.checklist_rounded,
                ),
              ]) ...[
                if (d != StockDirection.inward) const SizedBox(width: 8),
                Expanded(
                  child: _Move(
                    label: label,
                    icon: icon,
                    on: _direction == d,
                    onTap: () => _pick(d),
                  ),
                ),
              ],
            ],
          ),
          if (!count) ...[
            const SizedBox(height: 14),
            if (out) const FieldName('What happened to it?'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in stockReasons[_direction]!)
                  ChoiceChip(
                    label: Text(r.label),
                    selected: _reason == r.value,
                    onSelected: (_) => _change(() => _reason = r.value),
                  ),
              ],
            ),
          ],
          if (_reason == reasonOther) ...[
            const SizedBox(height: 14),
            const FieldName('Why?'),
            TextField(
              key: const ValueKey('stock-why'),
              controller: _why,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                hintText: 'A few words, for your records',
              ),
              onChanged: (_) => _change(() {}),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: FieldName(
                  count
                      ? 'How many did you count?'
                      : out
                      ? 'How many went out?'
                      : 'How many came in?',
                ),
              ),
              if (_receiving && !_kg)
                TextButton(
                  onPressed: () => _change(() => _byCrate = !_byCrate),
                  child: Text(
                    _byCrate ? 'Count one by one' : 'Count in crates',
                  ),
                ),
            ],
          ),
          if (_crated)
            Row(
              children: [
                Expanded(
                  child: _count('stock-crates', _crates, 'crates', first: true),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _count('stock-per-crate', _per, 'in each crate'),
                ),
              ],
            )
          else
            Row(
              children: [
                IconButton.filledTonal(
                  tooltip: 'One less',
                  style: _stepper,
                  onPressed: () => _step(-1),
                  icon: const Icon(Symbols.remove_rounded),
                ),
                const SizedBox(width: 8),
                Expanded(child: _count('stock-amount', _amount, null)),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'One more',
                  style: _stepper,
                  onPressed: () => _step(1),
                  icon: const Icon(Symbols.add_rounded),
                ),
              ],
            ),
          checkList(_fix),
          if (quantity != null && !blocked)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _outcome(quantity),
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ),
              ),
            ),
          if (_receiving && _item.cost > 0)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'You pay ${widget.desk.money(_item.cost)} for '
                  '${_kg ? '1 kg' : 'one'}.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                TextButton(
                  onPressed: _changeCost,
                  child: const Text('Price changed?'),
                ),
              ],
            ),
          if (_receiving && _orders.isNotEmpty) ...[
            const SizedBox(height: 10),
            const FieldName('Is it from an order?'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final o in [null, ..._orders])
                  ChoiceChip(
                    label: Text(o?.label ?? 'No'),
                    selected: _order?.id == o?.id,
                    onSelected: (_) => _change(() {
                      _order = o;
                      _orderChosen = true;
                    }),
                  ),
              ],
            ),
          ],
          if (_receiving && _order == null && widget.desk.takesNotes) ...[
            const SizedBox(height: 10),
            const FieldName('Note (optional)'),
            TextField(
              controller: _note,
              decoration: const InputDecoration(
                hintText: 'Invoice number, supplier',
              ),
            ),
          ],
          ErrorLine(_error),
        ],
      ),
    );
  }

  Widget _count(
    String key,
    TextEditingController controller,
    String? below, {
    bool first = false,
  }) => Column(
    children: [
      TextField(
        key: ValueKey(key),
        controller: controller,
        focusNode: below == null ? _amountFocus : null,
        autofocus: below == null || first,
        textAlign: TextAlign.center,
        keyboardType: numberKeys(decimal: _kg),
        inputFormatters: [numbersOnly(decimals: _kg ? 2 : 0)],
        style: const TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w700,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        decoration: InputDecoration(hintText: _kg ? '0.00' : '0'),
        onChanged: (_) => _change(() {}),
        onSubmitted: (_) => _save(),
      ),
      if (below != null) Hint(below),
    ],
  );
}

const _stepper = ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(52, 52)));

class _Move extends StatelessWidget {
  const _Move({
    required this.label,
    required this.icon,
    required this.on,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = on ? scheme.primary : scheme.onSurface;
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? scheme.primary.withValues(alpha: 0.1) : Colors.transparent,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: on ? scheme.primary : scheme.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 20, color: ink),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
