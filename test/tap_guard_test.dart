import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/shared/tap_guard.dart';

/// Two clicks, one action.
///
/// `onPressed: _busy ? null : _submit` only disables a button when the dialog
/// REBUILDS, which is the next frame. A mouse double-click lands two clicks
/// about 100–300ms apart, and a till that is mid-sync or mid-print can take
/// that long to paint, so both clicks reach the live callback. These tests
/// call twice with no frame in between, which is what that looks like.
void main() {
  group('guard', () {
    testWidgets('runs the action once while it is still running', (
      tester,
    ) async {
      var runs = 0;
      final gate = Completer<void>();
      late _GuardedState state;

      await tester.pumpWidget(
        MaterialApp(
          home: _Guarded(
            onRun: () async {
              runs++;
              await gate.future;
            },
            onState: (s) => state = s,
          ),
        ),
      );

      final calls = [state.go(), state.go(), state.go()];
      expect(state.isGuarded(), isTrue);
      gate.complete();
      await Future.wait(calls);

      expect(runs, 1);
      expect(state.isGuarded(), isFalse);
    });

    testWidgets('lets a deliberate second run through once the first is done', (
      tester,
    ) async {
      var runs = 0;
      late _GuardedState state;

      await tester.pumpWidget(
        MaterialApp(
          home: _Guarded(
            onRun: () async {
              runs++;
            },
            onState: (s) => state = s,
          ),
        ),
      );

      await state.go();
      await state.go();

      expect(runs, 2);
    });

    testWidgets('releases after the action throws, so a retry still works', (
      tester,
    ) async {
      var runs = 0;
      late _GuardedState state;

      await tester.pumpWidget(
        MaterialApp(
          home: _Guarded(
            onRun: () async {
              runs++;
              throw StateError('no connection');
            },
            onState: (s) => state = s,
          ),
        ),
      );

      await expectLater(state.go(), throwsStateError);
      await expectLater(state.go(), throwsStateError);

      expect(runs, 2);
    });

    testWidgets('keeps separate actions independent', (tester) async {
      var runs = 0;
      final gate = Completer<void>();
      late _GuardedState state;

      await tester.pumpWidget(
        MaterialApp(
          home: _Guarded(
            onRun: () async {
              runs++;
              await gate.future;
            },
            onState: (s) => state = s,
          ),
        ),
      );

      final calls = [state.go(tag: 'save'), state.go(tag: 'print')];
      gate.complete();
      await Future.wait(calls);

      // Saving a row and printing a report are not the same action.
      expect(runs, 2);
    });
  });

  group('runOnce', () {
    test('holds a second call with the same key', () async {
      var runs = 0;
      final gate = Completer<void>();
      Future<void> body() async {
        runs++;
        await gate.future;
      }

      final calls = [runOnce('report', body), runOnce('report', body)];
      gate.complete();
      await Future.wait(calls);

      expect(runs, 1);
    });

    test('lets a different key through', () async {
      var runs = 0;
      final gate = Completer<void>();
      Future<void> body() async {
        runs++;
        await gate.future;
      }

      final calls = [runOnce('report-a', body), runOnce('report-b', body)];
      gate.complete();
      await Future.wait(calls);

      expect(runs, 2);
    });
  });

  group('popOnce', () {
    testWidgets('pops the dialog, not the screen behind it', (tester) async {
      // Two clicks on Cancel used to pop the dialog AND the screen underneath,
      // throwing away whatever the user had open.
      final nav = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          home: const Scaffold(body: Text('till')),
        ),
      );

      nav.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('stock take'))),
      );
      await tester.pumpAndSettle();
      nav.currentState!.push(
        MaterialPageRoute<void>(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                popOnce(context);
                popOnce(context);
              },
              child: const Text('Cancel'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('stock take'), findsOneWidget);
      expect(find.text('till'), findsNothing);
    });
  });
}

/// A host for the mixin: one button's worth of guarded action, reachable from
/// the test so it can be called twice without a frame in between.
class _Guarded extends StatefulWidget {
  const _Guarded({required this.onRun, required this.onState});

  final Future<void> Function() onRun;
  final void Function(_GuardedState) onState;

  @override
  State<_Guarded> createState() => _GuardedState();
}

class _GuardedState extends State<_Guarded> with TapGuard {
  @override
  void initState() {
    super.initState();
    widget.onState(this);
  }

  Future<void> go({Object tag = 'default'}) => guard(widget.onRun, tag: tag);

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
