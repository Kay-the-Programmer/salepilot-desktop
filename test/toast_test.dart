import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:salepilot_desktop/core/theme.dart';
import 'package:salepilot_desktop/shared/toast.dart';

/// Pictures of the pill when `SHOTS` names a folder.
final _shots = Platform.environment['SHOTS'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final f in manifest.cast<Map<String, dynamic>>()) {
      final family = f['family'] as String;
      if (family != AppTokens.fontFamily &&
          !family.contains('MaterialSymbolsRounded')) {
        continue;
      }
      final loader = FontLoader(family);
      for (final a in f['fonts'] as List) {
        loader.addFont(
          rootBundle.load(Uri.decodeFull((a as Map)['asset'] as String)),
        );
      }
      await loader.load();
    }
  });

  final boundary = GlobalKey();
  final arrow = find.byIcon(Symbols.keyboard_arrow_down_rounded);

  /// A page to say things from.
  Future<BuildContext> open(
    WidgetTester tester, {
    Size size = const Size(1100, 720),
    bool dark = false,
    double text = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 0);
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    late BuildContext page;
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          home: Scaffold(
            appBar: AppBar(title: const Text('Till')),
            body: Builder(
              builder: (context) {
                page = context;
                return const TextField();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return page;
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    if (_shots == null) return;
    // Tests draw a shadow as a solid ring; a picture wants the real one.
    void redraw(RenderObject o) {
      o.markNeedsPaint();
      o.visitChildren(redraw);
    }

    debugDisableShadows = false;
    redraw(boundary.currentContext!.findRenderObject()!);
    await tester.pump();
    await tester.runAsync(() async {
      final image =
          await (boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_shots/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
    debugDisableShadows = true;
    redraw(boundary.currentContext!.findRenderObject()!);
    await tester.pump();
  }

  testWidgets('a small pill at the top centre; a tap opens the rest', (
    tester,
  ) async {
    final page = await open(tester);
    Toaster.of(page).show('K500.00 received', detail: '3 invoices updated.');
    await tester.pumpAndSettle();

    final width = tester.view.physicalSize.width;
    final pill = tester.getRect(
      find
          .ancestor(
            of: find.text('K500.00 received'),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(pill.top, 0 + 8);
    expect(pill.center.dx, closeTo(width / 2, 0.5));
    expect(pill.height, 44);
    expect(pill.width, lessThan(240));
    expect(find.text('3 invoices updated.'), findsNothing);
    expect(arrow, findsOneWidget);
    await shoot(tester, 'pill');

    await tester.tap(find.text('K500.00 received'));
    await tester.pumpAndSettle();
    expect(find.text('3 invoices updated.'), findsOneWidget);
    await shoot(tester, 'open');

    await tester.tap(find.byIcon(Symbols.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('K500.00 received'), findsNothing);
  });

  testWidgets('it goes by itself, a problem later than the rest', (
    tester,
  ) async {
    final page = await open(tester);
    Toaster.of(page).show('Settings saved');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Settings saved'), findsNothing);

    Toaster.of(page).show('Sale failed', problem: true);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Sale failed'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Sale failed'), findsNothing);
  });

  testWidgets('with nothing more to say it has no arrow, and a tap puts it '
      'away', (tester) async {
    final page = await open(tester);
    Toaster.of(page).show('Cart cleared.');
    await tester.pumpAndSettle();
    expect(arrow, findsNothing);
    await tester.tap(find.text('Cart cleared'));
    await tester.pumpAndSettle();
    expect(find.text('Cart cleared'), findsNothing);
  });

  testWidgets('a line too long for the pill opens to be read in full', (
    tester,
  ) async {
    const long =
        'Your subscription does not include table ordering, ask the owner to '
        'change the plan on the web';
    final page = await open(tester);
    Toaster.of(page).show(long, problem: true);
    await tester.pumpAndSettle();
    expect(arrow, findsOneWidget);
    final short = tester.getSize(find.text(long)).height;
    await shoot(tester, 'long-pill');
    await tester.tap(find.text(long));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text(long)).height, greaterThan(short * 2));
    await shoot(tester, 'long-open');
  });

  testWidgets('the rest can follow a line break', (tester) async {
    final page = await open(tester);
    Toaster.of(page).show('Table 4 is on the till\nTake payment to finish it.');
    await tester.pumpAndSettle();
    expect(find.text('Table 4 is on the till'), findsOneWidget);
    await tester.tap(find.text('Table 4 is on the till'));
    await tester.pumpAndSettle();
    expect(find.text('Take payment to finish it.'), findsOneWidget);
  });

  testWidgets('Undo is one tap on the pill, and only ever happens once', (
    tester,
  ) async {
    var undone = 0;
    final page = await open(tester);
    Toaster.of(
      page,
    ).show('Sugar removed', action: ToastAction('Undo', () => undone++));
    await tester.pumpAndSettle();
    await shoot(tester, 'undo');
    final at = tester.getCenter(find.text('Undo'));
    await tester.tapAt(at);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(find.text('Sugar removed'), findsNothing);
  });

  testWidgets('the newest replaces the last, but not one being read', (
    tester,
  ) async {
    final page = await open(tester);
    final toaster = Toaster.of(page);
    toaster.show('Added: Rice');
    toaster.show('Added: Milk');
    await tester.pumpAndSettle();
    expect(find.text('Added: Rice'), findsNothing);
    expect(find.text('Added: Milk'), findsOneWidget);

    toaster.show('Sale failed', detail: 'The printer is off.', problem: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sale failed'));
    await tester.pumpAndSettle();
    toaster.show('Receipt not printed', problem: true);
    toaster.show('Added: Bread');
    await tester.pumpAndSettle();
    expect(find.text('The printer is off.'), findsOneWidget);
    await tester.tap(find.text('Sale failed'));
    await tester.pumpAndSettle();
    expect(find.text('Sale failed'), findsNothing);
    expect(find.text('Receipt not printed'), findsOneWidget);
  });

  testWidgets('one that must not be missed is not pushed off', (tester) async {
    final page = await open(tester);
    final toaster = Toaster.of(page);
    toaster.show('Give change K30.00', keep: true);
    toaster.show('Receipt not printed', problem: true);
    toaster.show('Added: Bread');
    await tester.pumpAndSettle();
    expect(find.text('Give change K30.00'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    expect(find.text('Give change K30.00'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Give change K30.00'), findsNothing);
    expect(find.text('Receipt not printed'), findsOneWidget);

    // The next sale's change does take its place.
    toaster.show('Give change K5.00', keep: true);
    toaster.show('Give change K12.00', keep: true);
    await tester.pumpAndSettle();
    expect(find.text('Give change K12.00'), findsOneWidget);
  });

  testWidgets('it shows over a dialog, outlives it, and swipes away', (
    tester,
  ) async {
    final page = await open(tester);
    showDialog<void>(
      context: page,
      builder: (_) => const AlertDialog(title: Text('Receive payment')),
    );
    await tester.pumpAndSettle();
    final inside = tester.element(find.text('Receive payment'));
    final toaster = Toaster.of(inside);
    Navigator.of(inside).pop();
    await tester.pumpAndSettle();
    toaster.show('Payment received');
    await tester.pumpAndSettle();
    expect(find.text('Payment received').hitTestable(), findsOneWidget);

    showDialog<void>(
      context: page,
      builder: (_) => const AlertDialog(title: Text('Next')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Payment received').hitTestable(), findsOneWidget);

    await tester.fling(
      find.text('Payment received'),
      const Offset(0, -40),
      600,
    );
    await tester.pumpAndSettle();
    expect(find.text('Payment received'), findsNothing);
    expect(find.text('Next'), findsOneWidget);
  });

  testWidgets('touching it leaves the box being typed in alone', (
    tester,
  ) async {
    final page = await open(tester);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    bool typing() => tester
        .state<EditableTextState>(find.byType(EditableText))
        .widget
        .focusNode
        .hasFocus;
    expect(typing(), isTrue);
    Toaster.of(page).show('Rice added', detail: '3 in the cart');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rice added'), kind: ui.PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.text('3 in the cart'), findsOneWidget);
    expect(typing(), isTrue);
  });

  testWidgets('a screen reader is told all of it at once', (tester) async {
    final handle = tester.ensureSemantics();
    final page = await open(tester);
    Toaster.of(page).show('K500.00 received', detail: '3 invoices updated.');
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(
        find.bySemanticsLabel('K500.00 received. 3 invoices updated.'),
      ),
      matchesSemantics(
        label: 'K500.00 received. 3 invoices updated.',
        isLiveRegion: true,
        isButton: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });

  for (final dark in [false, true]) {
    testWidgets('fits a small screen with large text, '
        '${dark ? 'dark' : 'light'}', (tester) async {
      final page = await open(
        tester,
        size: const Size(320, 560),
        dark: dark,
        text: 1.6,
      );
      Toaster.of(page).show(
        'Product not found',
        detail: 'No product with barcode "6001240010001"',
        problem: true,
        action: ToastAction('Add', () {}),
      );
      await tester.pumpAndSettle();
      await shoot(tester, 'small-pill-${dark ? 'dark' : 'light'}');
      await tester.tap(find.text('Product not found'));
      await tester.pumpAndSettle();
      await shoot(tester, 'small-open-${dark ? 'dark' : 'light'}');
      expect(find.textContaining('6001240010001'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
