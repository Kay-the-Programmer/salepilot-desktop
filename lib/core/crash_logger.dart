import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Lightweight crash logging to a local file so field issues are diagnosable
/// without a hosted error service. Captures both framework (FlutterError) and
/// uncaught async (PlatformDispatcher) errors. Call once from main() before
/// runApp().
///
/// For richer reporting (breadcrumbs, dashboards) layer Sentry on top later —
/// the handlers here are the minimum needed to not fly blind in production.
File? _logFile;

Future<void> initCrashLogging() async {
  try {
    final dir = await getApplicationSupportDirectory();
    _logFile = File(p.join(dir.path, 'crash.log'));
  } catch (_) {
    // Can't resolve a directory — fall back to console-only.
  }

  final priorFlutterOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    priorFlutterOnError?.call(details);
    _append('FlutterError', details.exceptionAsString(), details.stack);
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    _append('Uncaught', error.toString(), stack);
    return true; // handled — don't crash the whole app on a stray async error
  };
}

void _append(String kind, String message, StackTrace? stack) {
  // In debug the console already shows it; still record so the file is useful
  // during pre-ship testing.
  try {
    _logFile?.writeAsStringSync(
      '${DateTime.now().toIso8601String()} [$kind] $message\n'
      '${stack ?? ''}\n\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {
    // Never let logging throw.
  }
}
