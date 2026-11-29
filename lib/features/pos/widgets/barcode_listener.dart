import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Listens for keystroke bursts characteristic of USB/Bluetooth HID barcode
/// scanners (rapid sequence of printable chars, usually terminated by a
/// configurable suffix).
///
/// Compatibility notes — the goal is that any keyboard-wedge scanner works
/// with factory settings:
/// - Terminators: Enter, numpad Enter, and Tab (the two common suffixes).
/// - No suffix at all: a burst that stops is auto-committed after a short
///   quiet period, provided the typing speed was scanner-fast (sustained
///   ≤ ~35ms/char is beyond human typing).
/// - Long codes (Code 128 etc.) from slower Bluetooth scanners: accepted when
///   either the whole burst fits [maxBurstDuration] or the average inter-key
///   gap is scanner-fast, so length never disqualifies a real scan.
/// - Scanning into the search box: focus on any node in [captureFocusNodes]
///   does NOT disable scanning — a qualifying burst is treated as a scan (the
///   POS clears the field afterwards). Other text fields keep the historical
///   behavior: typing is left alone entirely.
class BarcodeListener extends StatefulWidget {
  const BarcodeListener({
    super.key,
    required this.child,
    required this.onScan,
    this.paused = false,
    this.interKeyTimeout = const Duration(milliseconds: 70),
    this.maxBurstDuration = const Duration(milliseconds: 500),
    this.minLength = 4,
    this.captureFocusNodes = const [],
    this.clock,
  });

  final Widget child;
  final ValueChanged<String> onScan;
  final bool paused;
  final Duration interKeyTimeout;
  final Duration maxBurstDuration;
  final int minLength;
  /// Focus nodes (e.g. the catalog search field) whose focus should NOT
  /// suppress scan detection. A scan captured while one of these has focus
  /// still fires [onScan]; the owning widget is responsible for cleaning the
  /// scanned characters out of its field.
  final List<FocusNode> captureFocusNodes;
  /// Injectable time source for tests. Defaults to [DateTime.now].
  final DateTime Function()? clock;

  @override
  State<BarcodeListener> createState() => _BarcodeListenerState();
}

class _BarcodeListenerState extends State<BarcodeListener> {
  final _focusNode = FocusNode(debugLabel: 'barcode-listener', skipTraversal: true);
  final StringBuffer _buffer = StringBuffer();
  DateTime? _firstKeyAt;
  DateTime? _lastKeyAt;
  Timer? _flushTimer;

  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void dispose() {
    _flushTimer?.cancel();
    _focusNode.dispose();
    super.dispose();
  }

  /// True when the keystroke timing could only come from a scanner: the whole
  /// burst was fast, or the sustained per-char rate was (matters for long
  /// codes on slower Bluetooth scanners).
  bool _qualifies(String code, Duration burst) {
    if (code.length < widget.minLength) return false;
    if (burst <= widget.maxBurstDuration) return true;
    final avgMs = burst.inMilliseconds / (code.length - 1);
    return avgMs <= 40;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (widget.paused) {
      _reset();
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    // Let ordinary text fields handle typing normally — except the allow-listed
    // capture fields (the search box), where scans must keep working.
    final primary = FocusManager.instance.primaryFocus;
    final inCaptureField =
        primary != null && widget.captureFocusNodes.contains(primary);
    if (primary != null &&
        primary != _focusNode &&
        !inCaptureField &&
        _isTextInput(primary.context)) {
      _reset();
      return KeyEventResult.ignored;
    }

    final now = _now;
    if (_lastKeyAt != null && now.difference(_lastKeyAt!) > widget.interKeyTimeout) {
      _reset();
    }

    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.tab) {
      final code = _buffer.toString();
      final burst = (_firstKeyAt != null && _lastKeyAt != null)
          ? _lastKeyAt!.difference(_firstKeyAt!)
          : Duration.zero;
      _reset();
      if (_qualifies(code, burst)) {
        widget.onScan(code);
        // Consume the suffix so it can't submit a form / move focus.
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    final ch = event.character;
    if (ch != null && ch.length == 1 && ch.codeUnitAt(0) >= 0x20) {
      _firstKeyAt ??= now;
      _lastKeyAt = now;
      _buffer.write(ch);
      // Scanners configured with NO suffix: commit the burst once it goes
      // quiet. Never auto-commit inside a capture field — a human typing a
      // quick search there must not trigger phantom scans; suffix-less
      // scanning still works on the global surface.
      _flushTimer?.cancel();
      if (!inCaptureField) {
        _flushTimer = Timer(
          widget.interKeyTimeout + const Duration(milliseconds: 30),
          _flushIfScan,
        );
      }
    }
    return KeyEventResult.ignored;
  }

  /// Auto-commit for suffix-less scanners: only fires when the burst length
  /// and sustained speed are unambiguously scanner-like.
  void _flushIfScan() {
    final code = _buffer.toString();
    if (code.length < widget.minLength) return;
    final first = _firstKeyAt;
    final last = _lastKeyAt;
    if (first == null || last == null) return;
    final burst = last.difference(first);
    final avgMs =
        code.length > 1 ? burst.inMilliseconds / (code.length - 1) : 0.0;
    _reset();
    if (avgMs <= 35) widget.onScan(code);
  }

  void _reset() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _buffer.clear();
    _firstKeyAt = null;
    _lastKeyAt = null;
  }

  bool _isTextInput(BuildContext? ctx) {
    if (ctx == null) return false;
    final editable = ctx.findAncestorWidgetOfExactType<EditableText>();
    return editable != null;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _onKey,
      child: widget.child,
    );
  }
}
