import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'core/app_prefs.dart';
import 'core/config.dart';
import 'core/crash_logger.dart';
import 'core/receipt_printer.dart';
import 'features/auth/auth_controller.dart';

/// Opening size and minimum size for the window, fitted to the display.
///
/// The preferred 1280×800 doesn't fit a 1024×768 till screen — it used to open
/// larger than the desktop, pushing the cart sidebar and the checkout buttons
/// off the edge with no way to reach them. Both sizes are clamped to the
/// screen's usable area (minus the taskbar), so the whole window is always on
/// screen no matter how small the monitor is.
Future<(Size, Size)> _initialWindowSize() async {
  const preferred = Size(1280, 800);
  const preferredMin = Size(820, 600);
  try {
    final display = await screenRetriever.getPrimaryDisplay();
    final usable = display.visibleSize ?? display.size;
    // Leave a margin so the title bar and window borders stay grabbable.
    final maxW = (usable.width - 40).clamp(640.0, preferred.width);
    final maxH = (usable.height - 60).clamp(520.0, preferred.height);
    return (
      Size(maxW, maxH),
      Size(
        preferredMin.width <= maxW ? preferredMin.width : maxW,
        preferredMin.height <= maxH ? preferredMin.height : maxH,
      ),
    );
  } catch (_) {
    // Display query failed — the preferred size is still a sane default.
    return (preferred, preferredMin);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await initCrashLogging();

  // Runtime fallback for --dart-define config (prod.json next to the exe or
  // in the working directory) — makes `flutter run` and installed builds
  // behave the same without remembering --dart-define-from-file.
  await AppConfig.load();

  // Persisted config that must be ready before the first frame. The saved
  // server-URL override is a developer affordance (the login screen only
  // offers it in non-release builds) — release builds always use the
  // configured production API so a stale dev override can't strand them.
  final prefs = await AppPrefs.load();
  final apiBase =
      (kReleaseMode ? null : prefs.apiBaseUrl) ?? AppConfig.defaultApiBaseUrl;

  // Adopt a plugged-in USB printer before the first frame.
  //
  // This is the whole plug-and-play promise: a till that has never been
  // configured should print from its first sale, without anyone opening
  // settings. Cheap enough to sit in the startup path — a registry read and one
  // open-and-close per candidate — and it runs once, never overriding a printer
  // someone chose deliberately.
  if (Platform.isWindows) {
    try {
      await ReceiptPrinter(prefs).autoDetectUsbPrinter();
    } catch (_) {
      // A printer that cannot be found is not a reason to fail to start.
    }
  }

  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    final window = await _initialWindowSize();
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        size: window.$1,
        // Allow the window to shrink to tablet-ish widths; layouts reflow
        // responsively below ~1000 (see core/responsive.dart), and the POS
        // moves its cart into a slide-over below 900.
        minimumSize: window.$2,
        center: true,
        title: 'SalePilot POS',
        backgroundColor: Colors.transparent,
        titleBarStyle: TitleBarStyle.normal,
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }

  runApp(
    ProviderScope(
      overrides: [
        appPrefsProvider.overrideWithValue(prefs),
        apiBaseUrlProvider.overrideWith((ref) => apiBase),
      ],
      child: const SalePilotApp(),
    ),
  );
}
