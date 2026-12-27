/// Every problem in the catalogue, one after another, each with its fix on the
/// same screen. The same file in both Flutter apps, and the web's
/// `FixIssues.tsx`.
///
/// A fix is saved before the next problem shows, so stopping at any point
/// loses nothing that was done.
library;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/stock/cost_entry.dart';
import '../../../core/stock/product_checks.dart';
import 'cost_forms.dart';
import 'past_sales.dart';
import 'sheet_parts.dart';
import 'stock_desk.dart';

enum _Step { price, cost, crate, count, duplicate }

/// How a run ended.
typedef FixRunResult = ({int fixed, int left, bool offline});

class FixIssuesRun extends StatefulWidget {
  const FixIssuesRun({super.key, required this.desk, this.startAt});
  final StockDesk desk;

  /// The product whose problem was tapped.
  final String? startAt;

  @override
  State<FixIssuesRun> createState() => _FixIssuesRunState();
}

class _FixIssuesRunState extends State<FixIssuesRun> {
  // The run works on its own copy, changed as each fix is saved, so nothing
  // jumps about and no list has to be fetched between two problems.
  late List<CheckItem> _items = widget.desk.items;
  late final Set<String> _ok = {...widget.desk.okIssues};
  late Map<String, ProductIssue> _issues = _find();
  late List<String> _queue = fixQueue(
    _issues,
    startAt: widget.startAt,
    later: widget.desk.skippedIssues,
  );
  final _skipped = <String>{};
  int _fixed = 0;
  bool _offline = false;
  String _note = '';
  (String, _Step)? _other;

  StockDesk get _desk => widget.desk;

  Map<String, ProductIssue> _find() => productIssues(_items, _desk.money, _ok);

  List<String> get _open => [
    for (final id in _queue)
      if (_issues.containsKey(id)) id,
  ];

  void _close() => Navigator.of(
    context,
  ).pop<FixRunResult>((fixed: _fixed, left: _issues.length, offline: _offline));

  /// One is put right: count it and move on, or close when it was the only one.
  void _done(String name, {bool offline = false}) {
    if (!mounted) return;
    setState(() {
      _issues = _find();
      _fixed++;
      _offline = _offline || offline;
      _other = null;
      _note = offline
          ? '$name is saved on this device until you are online.'
          : '$name is saved.';
    });
    if (_queue.length <= 1 && _open.isEmpty) _close();
  }

  void _accept(Iterable<String> keys) {
    _ok.addAll(keys);
    _desk.accept(keys);
  }

  void _put(CheckItem item) =>
      _items = [for (final i in _items) i.id == item.id ? item : i];

  Future<void> _saveMoney(CheckItem item, MoneyPatch patch) async {
    final offline = await _desk.save(item, patch);
    final after = patch.applyTo(item);
    // Figures saved past a question were answered there, so the list does not
    // ask it again.
    _accept([
      for (final c in checkPrice(after, _desk.money, after))
        if (c.id == 'loss')
          okKey(IssueId.loss, after)
        else if (c.id == 'extra-zero')
          okKey(IssueId.extraZero, after),
    ]);
    _put(after);
    if (patch.cost != null &&
        !offline &&
        (after.cost - item.cost).abs() > 0.004 &&
        mounted) {
      await askAboutPastSales(context, _desk, item.id, item.cost);
    }
    _done(item.name, offline: offline);
  }

  void _sayRight(ProductIssue issue, CheckItem item) {
    // Said of a shared name, it is said of everything that shares it.
    final about = issue.id == IssueId.duplicate
        ? _items.where((o) => nameKey(o.name) == nameKey(item.name))
        : [item];
    _accept([for (final p in about) okKey(issue.id, p)]);
    _done(item.name);
  }

  /// Typed but not saved is the one thing that can be lost, so it is asked
  /// about.
  Future<bool> _mayLeave(FormFace face, CheckItem item) async {
    if (face.saving) return false;
    if (!face.dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Leave this one as it was?'),
            content: Text(
              'What you entered for ${item.name} is not saved yet.'
              '${_fixed > 0 ? ' Everything you fixed before it is.' : ''}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Go back'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Leave it'),
              ),
            ],
          ),
        ) ??
        false;
  }

  @override
  Widget build(BuildContext context) {
    final open = _open;
    final waiting = [
      for (final id in open)
        if (!_skipped.contains(_issues[id]!.key)) id,
    ];
    if (waiting.isEmpty) return _summary(open);

    final issue = _issues[waiting.first]!;
    final item = _items.firstWhere((p) => p.id == issue.productId);
    final twin = issue.fix == IssueFix.duplicate ? twinOf(item, _items) : null;
    final step = _other?.$1 == issue.key
        ? _other!.$2
        : switch (issue.fix) {
            IssueFix.price => _Step.price,
            IssueFix.cost => _Step.cost,
            IssueFix.count => _Step.count,
            IssueFix.duplicate => _Step.duplicate,
          };
    void go(_Step to) => setState(() => _other = (issue.key, to));

    Widget frame(BuildContext context, FormFace face) =>
        _frame(issue, item, step, waiting.length, face, go);
    // A new problem is a new form: nothing typed for the last one stays.
    final key = ValueKey('${issue.key}:${step.name}');
    return switch (step) {
      _Step.price => PriceForm(
        key: key,
        item: item,
        desk: _desk,
        frame: frame,
        onSave: (patch) => _saveMoney(item, patch),
        onCostIsCrate: () => go(_Step.crate),
        onRightAsIs: () => _sayRight(issue, item),
      ),
      _Step.cost || _Step.crate => CostForm(
        key: key,
        item: item,
        desk: _desk,
        frame: frame,
        costIsCrate: step == _Step.crate,
        onSave: (patch) => _saveMoney(item, patch),
      ),
      _Step.count => _CountForm(
        key: key,
        kg: item.kg,
        frame: frame,
        onSave: (counted) async {
          final offline = await _desk.count(item, counted);
          _put(item.copyWith(stock: counted));
          _done(item.name, offline: offline);
        },
      ),
      _Step.duplicate => _DuplicateForm(
        key: key,
        pair: [item, twin!],
        money: _desk.money,
        frame: frame,
        onMerge: (keep, drop, counted) async {
          await _desk.merge(keep, drop, counted);
          _put(keep.copyWith(stock: counted));
          _put(drop.copyWith(archived: true));
          _done(item.name);
        },
      ),
    };
  }

  Widget _frame(
    ProductIssue issue,
    CheckItem item,
    _Step step,
    int left,
    FormFace face,
    void Function(_Step) go,
  ) {
    final theme = Theme.of(context);
    final many = _queue.length > 1;
    final at = _queue.length - left + 1;
    final money = issue.id == IssueId.loss || issue.id == IssueId.extraZero;
    Future<void> close() async {
      if (await _mayLeave(face, item) && mounted) _close();
    }

    Future<void> skip() async {
      if (!await _mayLeave(face, item) || !mounted) return;
      _desk.skip(issue.key);
      setState(() {
        _skipped.add(issue.key);
        _note = '';
      });
    }

    return SheetFrame(
      title: item.name,
      subtitle: many ? '$at of ${_queue.length}' : null,
      busy: face.saving,
      mayClose: false,
      onClose: close,
      second: many ? 'Skip for now' : 'Cancel',
      onSecond: many ? skip : close,
      action: saveLabel(
        face.waiting,
        step == _Step.duplicate
            ? 'Keep this one'
            : left == 1
            ? 'Save'
            : 'Save and next',
      ),
      onAction: face.blocked ? null : face.submit,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (many) ...[
            LinearProgressIndicator(
              value: (at - 1) / _queue.length,
              semanticsLabel: 'Problems gone through',
              borderRadius: BorderRadius.circular(4),
            ),
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _note,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: face.saving ? null : close,
                  child: const Text('Continue later'),
                ),
              ],
            ),
          ],
          Text(
            '${issue.id.label[0].toUpperCase()}${issue.id.label.substring(1)}',
            style: theme.textTheme.titleSmall?.copyWith(
              color: money ? theme.colorScheme.error : null,
            ),
          ),
          Text(
            issue.id.advice,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          face.body,
          if (money)
            _link(
              step == _Step.price
                  ? 'The cost is wrong, not the price'
                  : 'The price is wrong, not the cost',
              face.saving
                  ? null
                  : () => go(step == _Step.price ? _Step.cost : _Step.price),
            ),
          if (issue.id == IssueId.duplicate)
            _link(
              'They are different products',
              face.saving ? null : () => _sayRight(issue, item),
            ),
        ],
      ),
    );
  }

  Widget _link(String label, VoidCallback? onTap) => Align(
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextButton(onPressed: onTap, child: Text(label)),
    ),
  );

  Widget _summary(List<String> open) {
    final left = open.length;
    return SheetFrame(
      title: left > 0 ? 'That is all for now' : 'All fixed',
      mayClose: false,
      onClose: _close,
      second: left > 0
          ? 'Go through ${left == 1 ? 'it' : 'the $left'} now'
          : null,
      onSecond: () => setState(() {
        _queue = open;
        _skipped.clear();
        _note = '';
      }),
      action: left > 0 ? 'Continue later' : 'Done',
      onAction: _close,
      body: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          children: [
            Icon(
              Symbols.check_circle_rounded,
              size: 48,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 10),
            Text(
              _fixed > 0
                  ? '$_fixed sorted out${left > 0 ? ', $left left' : ''}'
                  : left > 0
                  ? '$left still to do'
                  : 'Nothing to fix',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              left > 0
                  ? 'The ones you skipped stay on your stock list until you '
                        'are ready.'
                  : 'Nothing on your stock list needs a look.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// Stock went below zero: only somebody at the shelf knows the real number.
class _CountForm extends StatefulWidget {
  const _CountForm({
    super.key,
    required this.kg,
    required this.onSave,
    required this.frame,
  });
  final bool kg;
  final Future<void> Function(double counted) onSave;
  final FormFrame frame;

  @override
  State<_CountForm> createState() => _CountFormState();
}

class _CountFormState extends State<_CountForm> {
  final _counted = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _counted.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_counted.text.contains(RegExp(r'\d'))) {
      setState(() => _error = 'Enter how many are on the shelf. 0 is fine.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(roundCount(readNumber(_counted.text), kg: widget.kg));
    } catch (e) {
      if (mounted) setState(() => _error = failText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.frame(
    context,
    FormFace(
      saving: _saving,
      dirty: _counted.text.isNotEmpty,
      submit: _save,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NumberBox(
            key: const ValueKey('shelf-count'),
            label: widget.kg
                ? 'How many kg are on the shelf?'
                : 'How many are on the shelf?',
            controller: _counted,
            autofocus: true,
            hint: '0',
            decimals: widget.kg ? 2 : 0,
            onChanged: () => setState(() => _error = null),
            onSubmitted: _save,
          ),
          ErrorLine(_error),
        ],
      ),
    ),
  );
}

/// Two of the same: choose the one to keep, and say how many there really are.
class _DuplicateForm extends StatefulWidget {
  const _DuplicateForm({
    super.key,
    required this.pair,
    required this.money,
    required this.onMerge,
    required this.frame,
  });
  final List<CheckItem> pair;
  final Money money;
  final Future<void> Function(CheckItem keep, CheckItem drop, double? counted)
  onMerge;
  final FormFrame frame;

  @override
  State<_DuplicateForm> createState() => _DuplicateFormState();
}

class _DuplicateFormState extends State<_DuplicateForm> {
  // The pair as first shown: a half-finished save must not change the sum
  // under the user.
  late final _pair = widget.pair;
  late final bool _counted = _pair.every((p) => p.counted);
  late final bool _kg = _pair.any((p) => p.kg);
  late final List<double> _stocks = [
    for (final p in _pair) p.stock < 0 ? 0 : roundCount(p.stock, kg: _kg),
  ];
  late final _total = TextEditingController(
    text: plainNumber(roundCount(_stocks[0] + _stocks[1], kg: _kg)),
  );
  int? _keep;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _total.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final keep = _keep;
    if (_saving || keep == null) return;
    if (_counted && !_total.text.contains(RegExp(r'\d'))) {
      setState(() => _error = 'Enter how many there are altogether.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onMerge(
        _pair[keep],
        _pair[1 - keep],
        _counted ? roundCount(readNumber(_total.text), kg: _kg) : null,
      );
    } catch (e) {
      if (mounted) setState(() => _error = failText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => widget.frame(
    context,
    FormFace(
      saving: _saving,
      dirty: _keep != null,
      blocked: _keep == null,
      submit: _save,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const FieldName('Which one do you keep?'),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _card(0)),
                const SizedBox(width: 8),
                Expanded(child: _card(1)),
              ],
            ),
          ),
          if (_keep != null && _counted) ...[
            const SizedBox(height: 14),
            NumberBox(
              key: const ValueKey('both-count'),
              label: 'How many are there altogether?',
              controller: _total,
              hint: '0',
              decimals: _kg ? 2 : 0,
              enabled: !_saving,
              onChanged: () => setState(() => _error = null),
            ),
            Hint(
              '${countText(_stocks[0], kg: _kg)} on one and '
              '${countText(_stocks[1], kg: _kg)} on the other.',
            ),
          ],
          if (_keep != null)
            const Hint(
              'The other one is archived. Its past sales stay in your reports.',
            ),
          ErrorLine(_error),
        ],
      ),
    ),
  );

  Widget _card(int i) {
    final p = _pair[i], on = _keep == i;
    final theme = Theme.of(context), scheme = theme.colorScheme;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: on,
      child: Material(
        color: on ? scheme.surfaceContainerHigh : Colors.transparent,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            width: 2,
            color: on ? scheme.primary : scheme.outlineVariant,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _saving ? null : () => setState(() => _keep = i),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  on
                      ? Symbols.radio_button_checked_rounded
                      : Symbols.radio_button_unchecked_rounded,
                  size: 20,
                  color: on ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(height: 4),
                Text(p.name, style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                for (final line in [
                  'Sells for ${widget.money(p.price)}',
                  p.cost > 0 ? 'Costs ${widget.money(p.cost)}' : 'No cost',
                  if (p.counted) '${countText(p.stock, kg: p.kg)} in stock',
                  p.barcode.isEmpty ? 'No barcode' : 'Barcode ${p.barcode}',
                ])
                  Text(
                    line,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
