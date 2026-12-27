/// The pieces every cost and stock sheet is made of. The same file in both
/// Flutter apps.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/stock/product_checks.dart';

/// Lets through only what could become a number, with a dot or a comma. A
/// refused keystroke leaves the box as it was, so a barcode scanned into a
/// price is not half accepted.
TextInputFormatter numbersOnly({int decimals = 4}) {
  final ok = RegExp(
    decimals == 0 ? r'^\d*$' : '^\\d*([.,]\\d{0,$decimals})?\$',
  );
  return TextInputFormatter.withFunction(
    (before, after) => ok.hasMatch(after.text) ? after : before,
  );
}

TextInputType numberKeys({bool decimal = true}) =>
    TextInputType.numberWithOptions(decimal: decimal);

/// What a save button says while something is open.
String saveLabel(int waiting, String normal) => switch (waiting) {
  0 => normal,
  1 => 'Check 1 thing first',
  _ => 'Check $waiting things first',
};

/// Holds a save back until every question has an answer.
///
/// A check appears once the typing pauses, so "1" on the way to "100" is not
/// called a loss, and goes the moment it stops being true. "It's right" is
/// remembered for those exact numbers only: change one and it asks again.
mixin CheckGate<T extends StatefulWidget> on State<T> {
  final _firstOpen = GlobalKey();
  final _accepted = <String>{};
  Set<String>? _settled;
  Timer? _pause;
  String _signature = '';

  /// What is true of the figures as they stand now.
  List<Check> get checks;

  /// Call once at the top of build.
  void watchChecks() {
    final now = checks;
    final signature = now.map((c) => c.key).join('|');
    // What was wrong before anything was typed is shown straight away.
    _settled ??= {for (final c in now) c.key};
    if (signature == _signature) return;
    _signature = signature;
    _pause?.cancel();
    _pause = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _settled = {for (final c in checks) c.key});
    });
  }

  List<Check> get visibleChecks => [
    for (final c in checks)
      if ((_settled?.contains(c.key) ?? false) && !_accepted.contains(c.key)) c,
  ];

  List<Check> get _open => [
    for (final c in checks)
      if (c.level != CheckLevel.tip && !_accepted.contains(c.key)) c,
  ];

  int get checksWaiting =>
      _open.where((c) => _settled?.contains(c.key) ?? false).length;

  void acceptCheck(String key) => setState(() => _accepted.add(key));

  /// Call on Save. False means something is still open, and it is now on
  /// screen.
  bool passChecks() {
    if (_open.isEmpty) return true;
    setState(() => _settled = {for (final c in checks) c.key});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = _firstOpen.currentContext;
      if (at != null) {
        Scrollable.ensureVisible(
          at,
          alignment: 0.5,
          duration: const Duration(milliseconds: 200),
        );
      }
    });
    return false;
  }

  /// The checks for one part of the screen, each with what puts it right.
  Widget checkList(void Function(CheckFix fix) onFix, {Set<CheckField>? at}) {
    final all = visibleChecks;
    final first = all.where((c) => c.level != CheckLevel.tip).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in all)
          if (at == null || at.contains(c.field))
            Padding(
              key: identical(c, first) ? _firstOpen : ValueKey(c.id),
              padding: const EdgeInsets.only(top: 10),
              child: _CheckCard(
                check: c,
                onFix: onFix,
                onAccept: () => acceptedCheck(c),
              ),
            ),
      ],
    );
  }

  /// "It's right" was pressed. A sheet may have more to do than remember it.
  void acceptedCheck(Check check) => acceptCheck(check.key);

  @override
  void dispose() {
    _pause?.cancel();
    super.dispose();
  }
}

/// Amber, readable in light and dark.
({Color fill, Color line, Color ink}) amber(Brightness brightness) =>
    brightness == Brightness.light
    ? (
        fill: const Color(0xFFFFF6E5),
        line: const Color(0xFFF0C36D),
        ink: const Color(0xFF8A5300),
      )
    : (
        fill: const Color(0xFF33260F),
        line: const Color(0xFF7A5A1C),
        ink: const Color(0xFFFFC768),
      );

class _CheckCard extends StatelessWidget {
  const _CheckCard({
    required this.check,
    required this.onFix,
    required this.onAccept,
  });
  final Check check;
  final void Function(CheckFix fix) onFix;
  final VoidCallback onAccept;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final warm = amber(theme.brightness);
    final (fill, line, ink, icon) = switch (check.level) {
      CheckLevel.stop => (
        scheme.error.withValues(alpha: 0.08),
        scheme.error.withValues(alpha: 0.4),
        scheme.error,
        Symbols.error_rounded,
      ),
      CheckLevel.ask => (
        warm.fill,
        warm.line,
        warm.ink,
        Symbols.warning_rounded,
      ),
      CheckLevel.tip => (
        scheme.surfaceContainerHigh,
        scheme.outlineVariant,
        scheme.onSurfaceVariant,
        Symbols.info_rounded,
      ),
    };
    final tip = check.level == CheckLevel.tip;
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          border: Border.all(color: line),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 20, color: ink),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      check.text,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
              if (check.level == CheckLevel.ask || check.fixes.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 30, top: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final f in check.fixes)
                        tip
                            ? OutlinedButton(
                                style: _small,
                                onPressed: () => onFix(f),
                                child: Text(f.label),
                              )
                            : FilledButton(
                                style: _small,
                                onPressed: () => onFix(f),
                                child: Text(f.label),
                              ),
                      if (check.level == CheckLevel.ask)
                        OutlinedButton(
                          style: _small,
                          onPressed: onAccept,
                          child: const Text('It’s right'),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

const _small = ButtonStyle(
  minimumSize: WidgetStatePropertyAll(Size(48, 40)),
  padding: WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 14, vertical: 8),
  ),
);

/// A form as the sheet around it sees it. The form owns its state; the sheet
/// decides the title and what else is on it.
class FormFace {
  const FormFace({
    required this.body,
    required this.submit,
    this.saving = false,
    this.waiting = 0,
    this.dirty = false,
    this.blocked = false,
  });
  final Widget body;
  final VoidCallback submit;
  final bool saving;

  /// How many checks still need an answer.
  final int waiting;

  /// Something was typed that is not saved.
  final bool dirty;

  /// Nothing to save yet.
  final bool blocked;
}

typedef FormFrame = Widget Function(BuildContext context, FormFace face);

/// Title, a body that scrolls, and the buttons, which never do. It fits a
/// bottom sheet and a dialog alike.
class SheetFrame extends StatelessWidget {
  const SheetFrame({
    super.key,
    required this.title,
    this.subtitle,
    required this.body,
    this.action,
    this.onAction,
    this.busy = false,
    this.second,
    this.onSecond,
    this.onClose,
    this.mayClose = true,
  });

  final String title;
  final String? subtitle;
  final Widget body;
  final String? action;

  /// Null greys the button out.
  final VoidCallback? onAction;
  final bool busy;
  final String? second;
  final VoidCallback? onSecond;

  /// Defaults to closing the sheet.
  final VoidCallback? onClose;

  /// False sends the back button and a tap outside to [onClose] too.
  final bool mayClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.colorScheme.onSurfaceVariant;
    void close() {
      if (busy) return;
      final ask = onClose;
      ask == null ? Navigator.of(context).maybePop() : ask();
    }

    return PopScope(
      canPop: !busy && mayClose,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) close();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 8, 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge,
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: quiet,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: busy ? null : close,
                  icon: const Icon(Symbols.close_rounded),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
              child: body,
            ),
          ),
          if (action != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Row(
                children: [
                  if (second != null) ...[
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 150),
                      child: TextButton(
                        style: _big,
                        onPressed: busy ? null : onSecond ?? close,
                        child: Text(second!, textAlign: TextAlign.center),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: FilledButton(
                      style: _big,
                      onPressed: busy ? null : onAction,
                      child: Text(
                        busy ? 'Saving…' : action!,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

const _big = ButtonStyle(
  minimumSize: WidgetStatePropertyAll(Size(48, 48)),
  padding: WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  ),
);

/// A box for one number, with what it is the number OF above it.
class NumberBox extends StatelessWidget {
  const NumberBox({
    super.key,
    required this.label,
    required this.controller,
    this.focusNode,
    this.symbol,
    this.hint = '0.00',
    this.decimals = 4,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.enabled = true,
  });

  final String label;
  final TextEditingController controller;
  final FocusNode? focusNode;

  /// The shop's currency, shown inside the box.
  final String? symbol;
  final String hint;
  final int decimals;
  final VoidCallback? onChanged;
  final VoidCallback? onSubmitted;
  final bool autofocus;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      FieldName(label),
      TextField(
        controller: controller,
        focusNode: focusNode,
        autofocus: autofocus,
        enabled: enabled,
        keyboardType: numberKeys(decimal: decimals > 0),
        inputFormatters: [numbersOnly(decimals: decimals)],
        style: const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        decoration: InputDecoration(
          hintText: hint,
          // A prefixText hides until the box is focused; this does not.
          prefixIcon: symbol == null || symbol!.isEmpty
              ? null
              : Padding(
                  padding: const EdgeInsets.only(left: 14, right: 8),
                  child: Text(
                    symbol!,
                    style: TextStyle(
                      fontSize: 16,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
          prefixIconConstraints: const BoxConstraints(),
        ),
        onChanged: (_) => onChanged?.call(),
        onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
      ),
    ],
  );
}

class FieldName extends StatelessWidget {
  const FieldName(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
    ),
  );
}

/// A quiet line under a box.
class Hint extends StatelessWidget {
  const Hint(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class ErrorLine extends StatelessWidget {
  const ErrorLine(this.text, {super.key});
  final String? text;

  @override
  Widget build(BuildContext context) => text == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Semantics(
            liveRegion: true,
            child: Text(
              text!,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        );
}
