import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/theme.dart';

/// What the app says back: a small round pill at the top centre, one short
/// line, gone by itself. When there is more to say it carries a small arrow,
/// and a tap opens it into a card with the whole message.
///
/// The phone app has the same file (`lib/core/widgets/toast.dart`); only
/// [_Look] differs.

/// The one thing that can be done about a message. It sits on the pill itself,
/// so Undo is one tap and never has to be opened first. One short word: every
/// letter here is taken from the message.
@immutable
class ToastAction {
  const ToastAction(this.label, this.onPressed);

  final String label;
  final VoidCallback onPressed;
}

/// Where messages are shown. Above every page, sheet and dialog.
///
/// Take it before closing a sheet and use it after: it does not depend on the
/// screen it was taken from.
class Toaster {
  const Toaster._(this._overlay);

  factory Toaster.of(BuildContext context) =>
      Toaster._(Navigator.maybeOf(context, rootNavigator: true)?.overlay);

  final OverlayState? _overlay;

  static final _lines = Expando<_Line>();

  /// Says [short] on the pill. Keep it to what matters at a glance and put the
  /// rest in [detail], or after a line break when a message is passed along as
  /// one string. Anything cut off can still be opened and read.
  ///
  /// [problem] is for something that did not happen or needs attention.
  /// [keep] is for the few that cost money when they are missed: it stays
  /// longer, and whatever is said next waits behind it.
  void show(
    String short, {
    String? detail,
    bool problem = false,
    IconData? icon,
    ToastAction? action,
    bool keep = false,
  }) {
    final overlay = _overlay;
    if (overlay == null || !overlay.mounted) return;
    var line = _lines[overlay];
    if (line == null) {
      final made = _lines[overlay] = line = _Line();
      overlay.insert(OverlayEntry(builder: (_) => _ToastHost(made)));
    }
    final cut = short.indexOf('\n');
    if (cut > 0) {
      detail ??= short.substring(cut + 1);
      short = short.substring(0, cut);
    }
    line.show(
      _Toast(
        // One short line carries no full stop.
        short: _oneSentence.hasMatch(short)
            ? short.substring(0, short.length - 1)
            : short,
        detail: detail == null || detail.trim().isEmpty ? null : detail,
        problem: problem,
        icon: icon,
        action: action,
        keep: keep,
      ),
    );
  }

  static final _oneSentence = RegExp(r'^[^.]+\.$');
}

@immutable
class _Toast {
  const _Toast({
    required this.short,
    required this.detail,
    required this.problem,
    required this.icon,
    required this.action,
    required this.keep,
  });

  final String short;
  final String? detail;
  final bool problem;
  final IconData? icon;
  final ToastAction? action;
  final bool keep;

  /// Not to be lost behind something routine.
  bool get matters => keep || problem;

  Duration get stay => Duration(
    seconds: keep
        ? 10
        : problem || action != null
        ? 6
        : detail != null
        ? 5
        : 3,
  );
}

/// One message at a time: the newest replaces the last, because at a till only
/// the latest one matters. The next waits only for one that has been opened, and
/// so is being read, or one that must not be missed.
class _Line extends ChangeNotifier {
  _Toast? toast;
  _Toast? _next;
  bool open = false;

  void show(_Toast t) {
    if (open || (toast?.keep ?? false) && !t.keep) {
      if (!(_next?.matters ?? false) || t.matters) _next = t;
      return;
    }
    toast = t;
    notifyListeners();
  }

  void expand() {
    open = true;
    notifyListeners();
  }

  void close() {
    toast = _next;
    _next = null;
    open = false;
    notifyListeners();
  }
}

class _ToastHost extends StatefulWidget {
  const _ToastHost(this.line);

  final _Line line;

  @override
  State<_ToastHost> createState() => _ToastHostState();
}

class _ToastHostState extends State<_ToastHost>
    with SingleTickerProviderStateMixin {
  static const _move = Duration(milliseconds: 220);
  static const _reading = Duration(seconds: 12);

  late final AnimationController _in;
  late final CurvedAnimation _ease;
  Timer? _timer;

  /// What is drawn. Outlives the message itself while it slides away.
  _Toast? _drawn;

  /// The short line did not fit, so there is more to open.
  bool _cut = false;
  bool _still = false;

  /// A finger is on it and has not pushed it away yet.
  bool _held = false;

  @override
  void initState() {
    super.initState();
    _in = AnimationController(vsync: this, duration: _move)
      ..addStatusListener((status) {
        if (status == AnimationStatus.dismissed && mounted) {
          setState(() => _drawn = null);
        }
      });
    _ease = CurvedAnimation(parent: _in, curve: Curves.easeOutCubic);
    widget.line.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_drawn == null && widget.line.toast != null) _apply();
  }

  @override
  void dispose() {
    widget.line.removeListener(_changed);
    _timer?.cancel();
    _ease.dispose();
    _in.dispose();
    super.dispose();
  }

  void _changed() => setState(_apply);

  void _apply() {
    _in.duration = _still ? Duration.zero : _move;
    _startTimer();
    final toast = widget.line.toast;
    if (toast == null) {
      _in.reverse();
    } else {
      _drawn = toast;
      _in.forward();
    }
  }

  void _startTimer() {
    _timer?.cancel();
    final toast = widget.line.toast;
    if (toast == null) return;
    // Somebody using a screen reader needs longer than any clock to reach a
    // button, so it waits for them.
    if (toast.action != null && MediaQuery.accessibleNavigationOf(context)) {
      return;
    }
    _timer = Timer(widget.line.open ? _reading : toast.stay, widget.line.close);
  }

  void _act(ToastAction action) {
    // Two quick taps are one: the first has already taken the message down.
    if (!identical(widget.line.toast?.action, action)) return;
    widget.line.close();
    action.onPressed();
  }

  @override
  Widget build(BuildContext context) {
    final toast = _drawn;
    if (toast == null) return const SizedBox.shrink();
    final look = _Look.of(context);
    final open = widget.line.open;
    final screen = MediaQuery.sizeOf(context).width;

    Widget body = open
        ? SizedBox(
            width: math.min(screen - 24, 380),
            child: _card(toast, look),
          )
        : ConstrainedBox(
            constraints: BoxConstraints(maxWidth: math.min(screen - 32, 340)),
            child: _pill(toast, look),
          );
    if (!_still) {
      body = AnimatedSize(
        duration: _move,
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: body,
      );
    }

    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 8),
        child: IgnorePointer(
          // On its way out: a late tap must not undo something twice.
          ignoring: widget.line.toast == null,
          child: FadeTransition(
            opacity: _ease,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(0, -0.6),
                end: Offset.zero,
              ).animate(_ease),
              // Touching a message is not leaving the box being typed in: a
              // till's search box keeps the scanner.
              child: TextFieldTapRegion(
                child: MouseRegion(
                  onHover: (_) => _timer?.cancel(),
                  onExit: (_) => _startTimer(),
                  child: GestureDetector(
                    onVerticalDragStart: (_) => _held = true,
                    onVerticalDragUpdate: (d) {
                      // Any push upwards, and once for each finger: the next
                      // message may already be in its place.
                      if (!_held || d.delta.dy >= 0) return;
                      _held = false;
                      widget.line.close();
                    },
                    child: Material(
                      color: look.ground,
                      elevation: 4,
                      shadowColor: Colors.black.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(24),
                      clipBehavior: Clip.antiAlias,
                      child: body,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _icon(_Toast toast, _Look look) => Icon(
    toast.icon ??
        (toast.problem ? Symbols.error_rounded : Symbols.check_circle_rounded),
    size: 20,
    fill: 1,
    color: toast.problem
        ? look.bad
        : toast.icon == null
        ? look.good
        : look.accent,
  );

  /// The whole message for a screen reader, whichever shape it is in.
  Widget _spoken(_Toast toast, {required Widget child}) => Semantics(
    container: true,
    liveRegion: true,
    button: true,
    label: toast.detail == null
        ? toast.short
        : '${toast.short}. ${toast.detail}',
    child: child,
  );

  Widget _pill(_Toast toast, _Look look) {
    final style = look.text.copyWith(fontWeight: FontWeight.w600, height: 1.2);
    final action = toast.action;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: _spoken(
            toast,
            child: InkWell(
              onTap: () => toast.detail != null || _cut
                  ? widget.line.expand()
                  : widget.line.close(),
              child: ExcludeSemantics(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    12,
                    12,
                    action != null
                        ? 8
                        : toast.detail != null
                        ? 12
                        : 16,
                    12,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _icon(toast, look),
                      const SizedBox(width: 8),
                      Flexible(
                        child: LayoutBuilder(
                          builder: (context, box) {
                            _cut = _tooLong(toast.short, style, box.maxWidth);
                            return Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    toast.short,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: style,
                                  ),
                                ),
                                if (toast.detail != null || _cut) ...[
                                  const SizedBox(width: 2),
                                  Icon(
                                    Symbols.keyboard_arrow_down_rounded,
                                    size: 18,
                                    color: look.soft,
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (action != null)
          InkWell(
            onTap: () => _act(action),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 12, 16, 12),
              child: Text(
                action.label,
                maxLines: 1,
                style: style.copyWith(
                  color: look.accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _card(_Toast toast, _Look look) {
    final action = toast.action;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _spoken(
          toast,
          child: InkWell(
            onTap: widget.line.close,
            child: ExcludeSemantics(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 14, 14, action == null ? 16 : 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _icon(toast, look),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            toast.short,
                            maxLines: 6,
                            overflow: TextOverflow.ellipsis,
                            style: look.text.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (toast.detail != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              toast.detail!,
                              maxLines: 8,
                              overflow: TextOverflow.ellipsis,
                              style: look.text.copyWith(color: look.soft),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(Symbols.close_rounded, size: 20, color: look.soft),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (action != null)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: look.accent,
                  textStyle: look.text.copyWith(fontWeight: FontWeight.w700),
                ),
                onPressed: () => _act(action),
                child: Text(action.label),
              ),
            ),
          ),
      ],
    );
  }

  bool _tooLong(String text, TextStyle style, double room) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width > room;
  }
}

/// The colours, dark on the light look and light on the dark one, so it is
/// noticed without being loud.
class _Look {
  const _Look({
    required this.ground,
    required this.soft,
    required this.accent,
    required this.good,
    required this.bad,
    required this.text,
  });

  factory _Look.of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return _Look(
      ground: scheme.inverseSurface,
      soft: scheme.onInverseSurface.withValues(alpha: 0.75),
      accent: dark ? AppTokens.brandPrimary : AppTokens.brandPrimaryDark,
      good: dark ? const Color(0xFF15803D) : const Color(0xFF4ADE80),
      bad: dark ? AppTokens.brandDanger : const Color(0xFFFFB4AB),
      text: TextStyle(
        fontFamily: AppTokens.fontFamily,
        fontFamilyFallback: AppTokens.fontFallback,
        fontSize: 14,
        height: 1.4,
        letterSpacing: 0,
        color: scheme.onInverseSurface,
      ),
    );
  }

  final Color ground;
  final Color soft;
  final Color accent;
  final Color good;
  final Color bad;
  final TextStyle text;
}
