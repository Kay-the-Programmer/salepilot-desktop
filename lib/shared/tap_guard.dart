import 'package:flutter/widgets.dart';

/// One action per click.
///
/// `onPressed: _busy ? null : _save` only disables a button on the NEXT frame,
/// because that is when the widget rebuilds. A mouse double-click lands two
/// clicks about 100–300ms apart, and a till that is mid-sync or mid-print can
/// easily take that long to paint — so both clicks reach the live callback and
/// the handler runs twice. The shop then gets two expenses, two stock
/// adjustments, or two of whatever was being saved.
///
/// The flag here is a plain field, set before the first `await`, so the second
/// click is dropped in the same frame it arrives in. It is not a replacement
/// for disabling the button — that is what the cashier sees — it is the part
/// that is already true the instant the first click is handled.
///
/// This is the same guard `PosScreen._charge` has carried since the two-tap
/// checkout landed, pulled out so every other dialog can share it.
///
/// ```dart
/// class _DialogState extends ConsumerState<Dialog> with TapGuard {
///   Future<void> _submit() => guard(_submitGuarded);
/// }
/// ```
///
/// Pass a [tag] when one screen has several independent actions that may
/// legitimately overlap (saving a row while a report prints).
mixin TapGuard<T extends StatefulWidget> on State<T> {
  final Set<Object> _running = <Object>{};

  /// Whether [tag] is mid-flight. Useful for a spinner that needs no `setState`
  /// of its own, and for `onPressed: isGuarded() ? null : _save`.
  bool isGuarded([Object tag = 'default']) => _running.contains(tag);

  /// Runs [action] unless the same [tag] is already running, in which case the
  /// call is dropped and `null` comes back.
  Future<R?> guard<R>(
    Future<R> Function() action, {
    Object tag = 'default',
  }) async {
    if (_running.contains(tag)) return null;
    _running.add(tag);
    try {
      return await action();
    } finally {
      _running.remove(tag);
    }
  }
}

/// The same guard for code with no [State] to hang a flag on: a top-level
/// function, or a handler on a stateless widget.
final Set<Object> _globalRunning = <Object>{};

Future<R?> runOnce<R>(Object key, Future<R> Function() action) async {
  if (_globalRunning.contains(key)) return null;
  _globalRunning.add(key);
  try {
    return await action();
  } finally {
    _globalRunning.remove(key);
  }
}

/// Pops [context] once, even if the button behind it was clicked twice.
///
/// A second click on Cancel pops the dialog AND the screen underneath it,
/// throwing away whatever the user had open. The route is only popped while it
/// is still the one on top.
///
/// Returns whether this call is the one that popped, so a handler that does
/// something as well as closing can bail out when it is the second tap:
///
/// ```dart
/// onPressed: () {
///   if (!popOnce(ctx)) return;
///   ref.read(provider.notifier).deleteHeldSale(index);
/// }
/// ```
bool popOnce<T>(BuildContext context, [T? result]) {
  final route = ModalRoute.of(context);
  if (route != null && !route.isCurrent) return false;
  Navigator.of(context).pop<T>(result);
  return true;
}
