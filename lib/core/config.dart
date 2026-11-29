import 'dart:convert';
import 'dart:io';

class AppConfig {
  static const String _definedApiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: '',
  );

  static const String appName = 'SalePilot POS';
  static const Duration apiTimeout = Duration(seconds: 20);

  static const String _definedBillingUrl = String.fromEnvironment(
    'BILLING_URL',
    defaultValue: '',
  );

  // ---------------------------------------------------------------------------
  // Google / Firebase sign-in.
  //
  // Firebase project: `salepilot-ae09f` (shared with the web/mobile apps and the
  // s-back backend). FIREBASE_API_KEY below defaults to that project's Web API
  // key — the same one the backend verifies tokens against — so it needs no
  // override (Firebase Web API keys are not secrets).
  //
  // The desktop loopback flow needs its OWN OAuth client of type *Desktop app*
  // in project `salepilot-ae09f` — the existing Web/iOS/Android clients won't
  // work (Web clients reject loopback random-port redirects). Supply it via
  // --dart-define / --dart-define-from-file=prod.json, or just have prod.json
  // present at runtime (see [load] below).
  // ---------------------------------------------------------------------------
  static const String _definedGoogleOAuthClientId = String.fromEnvironment(
    'GOOGLE_OAUTH_CLIENT_ID',
    defaultValue: '',
  );

  static const String _definedGoogleOAuthClientSecret = String.fromEnvironment(
    'GOOGLE_OAUTH_CLIENT_SECRET',
    defaultValue: '',
  );

  static const String _definedFirebaseApiKey = String.fromEnvironment(
    'FIREBASE_API_KEY',
    defaultValue: '',
  );

  /// Values read from a `prod.json` found at runtime (see [load]). Compile-time
  /// --dart-define values always take precedence over these.
  static Map<String, String> _fileConfig = const {};

  static String _resolve(String defined, String key, String fallback) {
    if (defined.isNotEmpty) return defined;
    return _fileConfig[key] ?? fallback;
  }

  static String get defaultApiBaseUrl => _resolve(
      _definedApiBaseUrl, 'API_BASE_URL', 'http://localhost:5000/api');

  /// Web billing page opened from the subscription gate ("Manage subscription").
  static String get billingUrl => _resolve(_definedBillingUrl, 'BILLING_URL',
      'https://www.salepilot.space/subscription');

  static String get googleOAuthClientId =>
      _resolve(_definedGoogleOAuthClientId, 'GOOGLE_OAUTH_CLIENT_ID', '');

  static String get googleOAuthClientSecret => _resolve(
      _definedGoogleOAuthClientSecret, 'GOOGLE_OAUTH_CLIENT_SECRET', '');

  static String get firebaseApiKey => _resolve(_definedFirebaseApiKey,
      'FIREBASE_API_KEY', 'AIzaSyBqcS-rap5P5jRl7nhfdESKWEJtZb4Zy8c');

  /// True when the desktop Google sign-in flow has everything it needs.
  static bool get googleSignInConfigured =>
      googleOAuthClientId.isNotEmpty && firebaseApiKey.isNotEmpty;

  /// Loads `prod.json` as a runtime fallback for values not baked in via
  /// --dart-define. Looked up next to the executable first (installed/release
  /// runs), then in the current working directory (covers `flutter run` from
  /// the project root, where prod.json lives). Call once from main() before
  /// runApp; missing or malformed files are ignored.
  static Future<void> load() async {
    final candidates = <String>[
      File(Platform.resolvedExecutable).parent.path,
      Directory.current.path,
    ];
    for (final dir in candidates) {
      final file = File('$dir${Platform.pathSeparator}prod.json');
      try {
        if (!await file.exists()) continue;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          _fileConfig = {
            for (final e in decoded.entries)
              if (e.value is String) e.key.toString(): e.value as String,
          };
        }
        return;
      } catch (_) {
        // Unreadable/invalid file — fall through to the next candidate.
      }
    }
  }
}
