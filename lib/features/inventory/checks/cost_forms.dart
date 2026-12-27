/// Where a cost or a price is typed. The same file in both Flutter apps, and
/// the web's `CostEntry.tsx` and `PriceSheet.tsx`.
library;

import 'package:flutter/material.dart';

import '../../../core/stock/cost_entry.dart';
import '../../../core/stock/product_checks.dart';
import 'sheet_parts.dart';
import 'stock_desk.dart';

/// What has been typed about a cost, however the shop buys it.
class CostInput {
  /// [costIsCrate] when the recorded cost was really a whole crate's price.
  factory CostInput([CheckItem? item, bool costIsCrate = false]) {
    final typed = item != null && item.cost > 0 ? plainNumber(item.cost) : '';
    final fromCrate =
        item != null &&
        costCameFromCrate(
          cratePrice: item.cratePrice,
          perCrate: item.perCrate,
          cost: item.cost,
        );
    return CostInput._(
      cost: typed,
      crate: costIsCrate
          ? typed
          : fromCrate
          ? plainNumber(item.cratePrice)
          : '',
      per: item != null && item.perCrate > 1 ? plainNumber(item.perCrate) : '',
      byCrate: fromCrate || costIsCrate,
      kg: item?.kg ?? false,
      hadCratePrice: (item?.cratePrice ?? 0) > 0,
    );
  }

  CostInput._({
    required String cost,
    required String crate,
    required String per,
    required this.byCrate,
    required this.kg,
    required this.hadCratePrice,
  }) : _opened = (cost, crate, per),
       cost = TextEditingController(text: cost),
       crate = TextEditingController(text: crate),
       per = TextEditingController(text: per);

  final (String, String, String) _opened;

  /// A crate price is on record, and has to be cleared once it is wrong.
  final bool hadCratePrice;
  final TextEditingController cost;
  final TextEditingController crate;
  final TextEditingController per;
  final costFocus = FocusNode();
  final crateFocus = FocusNode();
  final perFocus = FocusNode();
  bool byCrate;

  /// Weighed goods are costed per kg and never by the crate.
  bool kg;

  bool get crated => byCrate && !kg;

  /// The cost of ONE, or 0 until there is one.
  double get each =>
      crated ? unitCostOf(crate.text, per.text) : readNumber(cost.text);

  /// Why this cannot be saved as it stands. Empty boxes are not a problem.
  String? get problem => crated ? crateProblem(crate.text, per.text) : null;

  bool get dirty => (cost.text, crate.text, per.text) != _opened;

  FocusNode get missing => !crated
      ? costFocus
      : crate.text.isEmpty
      ? crateFocus
      : perFocus;

  /// The number typed as the cost of one was a whole crate's.
  void costWasCrate() {
    crate.text = cost.text;
    byCrate = true;
    // The box it moves to is not on screen until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (perFocus.context != null) perFocus.requestFocus();
    });
  }

  MoneyPatch get patch => crated
      ? MoneyPatch(
          cost: each,
          cratePrice: readNumber(crate.text),
          perCrate: readNumber(per.text).floor(),
        )
      // The old crate price no longer explains the cost.
      : MoneyPatch(cost: each, cratePrice: hadCratePrice ? 0 : null);

  void dispose() {
    for (final c in [cost, crate, per]) {
      c.dispose();
    }
    for (final f in [costFocus, crateFocus, perFocus]) {
      f.dispose();
    }
  }
}

/// The one place a cost is typed. "One at a time" and "By the crate" sit above
/// the box they change, so the choice is made before the number is, and each
/// box says in words what it is the price OF.
class CostFields extends StatelessWidget {
  const CostFields({
    super.key,
    required this.input,
    required this.money,
    required this.symbol,
    required this.onChanged,
    this.onSubmitted,
  });

  final CostInput input;
  final Money money;
  final String symbol;
  final VoidCallback onChanged;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final each = input.each;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!input.kg) ...[
          const FieldName('How do you buy it?'),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('One at a time')),
              ButtonSegment(value: true, label: Text('By the crate or box')),
            ],
            selected: {input.byCrate},
            onSelectionChanged: (s) {
              input.byCrate = s.first;
              onChanged();
            },
          ),
          const SizedBox(height: 14),
        ],
        if (input.crated) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: NumberBox(
                  key: const ValueKey('crate-price'),
                  label: 'Price of a whole crate',
                  controller: input.crate,
                  focusNode: input.crateFocus,
                  symbol: symbol,
                  onChanged: onChanged,
                  onSubmitted: onSubmitted,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: NumberBox(
                  key: const ValueKey('per-crate'),
                  label: 'How many in it',
                  controller: input.per,
                  focusNode: input.perFocus,
                  hint: '24',
                  decimals: 0,
                  onChanged: onChanged,
                  onSubmitted: onSubmitted,
                ),
              ),
            ],
          ),
          Hint(
            each > 0
                ? 'So one costs you ${money(each)}.'
                : 'Fill in both and the cost of one is worked out for you.',
          ),
        ] else
          NumberBox(
            key: const ValueKey('cost-of-one'),
            label: 'You pay for ${input.kg ? '1 kg' : 'ONE'}',
            controller: input.cost,
            focusNode: input.costFocus,
            symbol: symbol,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
          ),
      ],
    );
  }
}

/// A loss or an extra zero is asked about again here, even if it was there
/// before: this sheet was opened to put it right.
Check _asked(Check c) =>
    c.id == 'loss' || c.id == 'extra-zero' ? c.as(level: CheckLevel.ask) : c;

String failText(Object error) => error is DeskException
    ? error.message
    : 'Could not save. Check your connection and try again.';

typedef SaveMoney = Future<void> Function(MoneyPatch patch);

class CostForm extends StatefulWidget {
  const CostForm({
    super.key,
    required this.item,
    required this.desk,
    required this.onSave,
    required this.frame,
    this.costIsCrate = false,
  });

  final CheckItem item;
  final StockDesk desk;

  /// Throws when it did not save.
  final SaveMoney onSave;
  final bool costIsCrate;
  final FormFrame frame;

  @override
  State<CostForm> createState() => _CostFormState();
}

class _CostFormState extends State<CostForm> with CheckGate {
  late final _input = CostInput(widget.item, widget.costIsCrate);
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Straight to the one number that is missing.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _input.missing.requestFocus();
    });
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  List<Check> get checks {
    final each = _input.each;
    if (each <= 0) return const [];
    return [
      for (final c in checkPrice(
        widget.item.copyWith(cost: each),
        widget.desk.money,
        widget.item,
      ))
        if (c.id != 'no-price')
          // Already buying by the crate: that is not the slip.
          _input.crated && c.id == 'loss'
              ? _asked(c).as(fixes: const [])
              : _asked(c).as(fixes: c.id == 'extra-zero' ? const [] : null),
    ];
  }

  Future<void> _save() async {
    if (_saving) return;
    final problem = _input.problem;
    if (problem != null || _input.each <= 0) {
      setState(() => _error = problem ?? 'Enter what it costs.');
      return;
    }
    if (!passChecks()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(_input.patch);
    } catch (e) {
      if (mounted) setState(() => _error = failText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    watchChecks();
    final money = widget.desk.money;
    final each = _input.each, price = widget.item.price;
    return widget.frame(
      context,
      FormFace(
        saving: _saving,
        waiting: checksWaiting,
        dirty: _input.dirty,
        submit: _save,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CostFields(
              input: _input,
              money: money,
              symbol: widget.desk.currencySymbol,
              onChanged: () => setState(() => _error = null),
              onSubmitted: _save,
            ),
            if (each > 0 && price > each)
              Hint(
                'You sell it for ${money(price)}, so you make '
                '${money(price - each)} on each.',
              ),
            checkList((fix) {
              if (fix.kind == FixKind.crate) setState(_input.costWasCrate);
            }),
            ErrorLine(_error),
          ],
        ),
      ),
    );
  }
}

class PriceForm extends StatefulWidget {
  const PriceForm({
    super.key,
    required this.item,
    required this.desk,
    required this.onSave,
    required this.onCostIsCrate,
    required this.frame,
    this.onRightAsIs,
  });

  final CheckItem item;
  final StockDesk desk;
  final SaveMoney onSave;

  /// The price was fine and the cost was a whole crate's.
  final VoidCallback onCostIsCrate;

  /// "It's right", said of the figures exactly as they already are.
  final VoidCallback? onRightAsIs;
  final FormFrame frame;

  @override
  State<PriceForm> createState() => _PriceFormState();
}

class _PriceFormState extends State<PriceForm> with CheckGate {
  late final _price = TextEditingController(
    text: widget.item.price > 0 ? plainNumber(widget.item.price) : '',
  );
  SuggestedPrice? _hint;
  bool _saving = false;
  String? _error;

  double get _typed => readNumber(_price.text);

  @override
  void initState() {
    super.initState();
    if (widget.item.cost > 0) _suggest();
  }

  Future<void> _suggest() async {
    try {
      final hint = await widget.desk.priceForCost(
        widget.item.cost,
        widget.item.categoryId,
      );
      final now = widget.item.price;
      // Far above what it sells for now, it is the cost that looks wrong: a
      // price worked out from a whole crate's cost is not one to offer.
      if (!mounted || hint == null || now > 0 && hint.price > now * 3) return;
      setState(() => _hint = hint);
    } catch (_) {
      // A suggestion, never an error.
    }
  }

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  @override
  List<Check> get checks => [
    for (final c in checkPrice(
      widget.item.copyWith(price: _typed),
      widget.desk.money,
      widget.item,
    ))
      if (c.id != 'no-price') _asked(c),
  ];

  @override
  void acceptedCheck(Check check) {
    final asIs =
        _typed == widget.item.price &&
        (check.id == 'loss' || check.id == 'extra-zero');
    if (asIs && widget.onRightAsIs != null) {
      widget.onRightAsIs!();
    } else {
      super.acceptedCheck(check);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_typed <= 0) {
      setState(() => _error = 'Enter what you sell it for.');
      return;
    }
    if (!passChecks()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(MoneyPatch(price: _typed));
    } catch (e) {
      if (mounted) setState(() => _error = failText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    watchChecks();
    final money = widget.desk.money;
    final each = widget.item.kg ? '1 kg' : 'one';
    final cost = widget.item.cost, hint = _hint;
    return widget.frame(
      context,
      FormFace(
        saving: _saving,
        waiting: checksWaiting,
        dirty: _typed != widget.item.price,
        submit: _save,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NumberBox(
              key: const ValueKey('sell-price'),
              label: 'You sell $each for',
              controller: _price,
              symbol: widget.desk.currencySymbol,
              onChanged: () => setState(() => _error = null),
              onSubmitted: _save,
            ),
            if (hint != null && (hint.price - _typed).abs() > 0.004)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: OutlinedButton(
                  onPressed: () =>
                      setState(() => _price.text = plainNumber(hint.price)),
                  child: Text('Use ${money(hint.price)} (${hint.why})'),
                ),
              ),
            Hint(
              cost > 0
                  ? 'You pay ${money(cost)}.'
                        '${_typed > cost ? ' You make ${money(_typed - cost)} on $each.' : ''}'
                  : 'No cost recorded for this product yet.',
            ),
            checkList((fix) {
              if (fix.kind == FixKind.crate) {
                widget.onCostIsCrate();
              } else if (fix.kind == FixKind.price) {
                setState(() => _price.text = plainNumber(fix.value));
              }
            }),
            ErrorLine(_error),
          ],
        ),
      ),
    );
  }
}
