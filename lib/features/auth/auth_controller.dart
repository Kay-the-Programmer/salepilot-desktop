import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_prefs.dart';
import '../../core/config.dart';
import '../../data/api/api_client.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/storage/secure_store.dart';
import '../subscription/subscription.dart';
import 'google_signin_desktop.dart';

final secureStoreProvider = Provider<SecureStore>((ref) => SecureStore());

/// Overridden in main() with the loaded SharedPreferences instance.
final appPrefsProvider = Provider<AppPrefs>(
  (ref) => throw UnimplementedError('appPrefsProvider must be overridden in main()'),
);

/// Initial value is overridden in main() with the persisted server URL (or the
/// compile-time default). Changing it from the login screen also persists via
/// [appPrefsProvider] so it survives restarts.
final apiBaseUrlProvider = StateProvider<String>((ref) => AppConfig.defaultApiBaseUrl);

final Provider<ApiClient> apiClientProvider = Provider<ApiClient>((ref) {
  final store = ref.watch(secureStoreProvider);
  final baseUrl = ref.watch(apiBaseUrlProvider);
  return ApiClient(
    baseUrl: baseUrl,
    tokenProvider: () => store.readToken(),
    onUnauthorized: () async {
      await store.clearAuth();
      ref.read(authStateProvider.notifier).clear();
    },
    onForbidden: (message, {String? code}) async {
      // Only treat store/subscription blocks as an access gate — other 403s
      // (e.g. a role lacking a specific permission) shouldn't lock the app.
      // Prefer the backend's code when it sent one; fall back to the message
      // sniff for older servers that didn't.
      const gating = {'STORE_INACTIVE', 'SUBSCRIPTION_CANCELED', 'SUBSCRIPTION_REQUIRED'};
      final m = message.toLowerCase();
      if ((code != null && gating.contains(code)) ||
          (code == null && (m.contains('subscription') || m.contains('store')))) {
        ref.read(authStateProvider.notifier).flagAccessBlocked(message);
      }
    },
  );
});

final Provider<AuthRepository> authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(api: ref.watch(apiClientProvider), store: ref.watch(secureStoreProvider));
});

class AuthState {
  const AuthState({this.session, this.loading = false, this.error, this.accessBlockedReason, this.unverifiedEmail});
  final AuthSession? session;
  final bool loading;
  final String? error;
  /// Set when the server returned a store/subscription 403 mid-session — the
  /// subscription gate uses this to block access even if cached status looked ok.
  final String? accessBlockedReason;

  /// The address a sign-in was just refused for because its email has never
  /// been confirmed. The server has sent it a fresh code, so the next step is
  /// asking for that code, not printing the refusal.
  final String? unverifiedEmail;

  bool get isAuthed => session != null;

  AuthState copyWith({
    AuthSession? session,
    bool? loading,
    String? error,
    String? accessBlockedReason,
    bool clearError = false,
    bool clearSession = false,
    bool clearAccessBlock = false,
  }) {
    return AuthState(
      session: clearSession ? null : (session ?? this.session),
      loading: loading ?? this.loading,
      error: clearError ? null : (error ?? this.error),
      accessBlockedReason:
          clearAccessBlock ? null : (accessBlockedReason ?? this.accessBlockedReason),
    );
  }
}

class AuthController extends StateNotifier<AuthState> {
  /// Sign-out does not move `loading`, so it keeps its own re-entrancy flag.
  bool _loggingOut = false;

  AuthController(this._repo) : super(const AuthState());

  final AuthRepository _repo;

  Future<void> restore() async {
    final session = await _repo.restoreSession();
    if (session != null) {
      state = state.copyWith(session: session);
      // Refresh subscription/profile in the background so the gate reflects the
      // latest server state (no-op if offline — cached fields drive the gate).
      unawaited(refreshSubscription());
    }
  }

  /// Re-fetch the current user (incl. subscription) from the server and re-cache
  /// it. Silent on failure so an offline POS keeps running on cached status.
  Future<void> refreshSubscription() async {
    final session = state.session;
    if (session == null) return;
    try {
      final user = await _repo.refreshMe();
      // Signed out, or handed to somebody else, while the server was answering.
      if (state.session?.token != session.token) return;
      // Only lift a prior 403 gate if the store genuinely came back to life.
      // /auth/me is store-agnostic on the server (returns 200 even when
      // suspended), so a blind clear here would let the gate flicker away on
      // launch/"re-check" for a still-suspended store. Keep the block — and its
      // reason — while the refreshed profile still reports a gated state.
      //
      // The verdict is the same one the gate uses, so "still blocked?" can
      // never drift from "locked?" — including the paid-only lapse case, where
      // the refreshed dates still put the store past its grace window.
      final refreshed = SubscriptionInfo(
        status: user.subscriptionStatus,
        endsAt: user.subscriptionEndsAtDate,
        storeStatus: user.storeStatus,
      );
      final stillBlocked = refreshed.storeHardBlocked;
      // This runs every minute, so leave the screens alone when nothing changed.
      if (jsonEncode(user.toJson()) == jsonEncode(state.session!.user.toJson()) &&
          (stillBlocked || state.accessBlockedReason == null)) {
        return;
      }
      state = state.copyWith(
        session: AuthSession(user: user, token: session.token),
        clearAccessBlock: !stillBlocked,
      );
    } catch (_) {
      // Offline / transient / 403 — keep cached session; the 403 path already
      // flags accessBlockedReason via the API client.
    }
  }

  /// Called by the API client when a store/subscription 403 is seen mid-session.
  void flagAccessBlocked(String reason) {
    if (state.accessBlockedReason != reason) {
      state = state.copyWith(accessBlockedReason: reason);
    }
  }

  Future<void> login(String email, String password) async {
    if (state.loading) return;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final session = await _repo.login(email: email, password: password);
      state = AuthState(session: session);
    } on ApiException catch (e) {
      final body = e.body;
      if (e.statusCode == 403 &&
          body is Map &&
          (body['code'] == 'EMAIL_NOT_VERIFIED' || body['requiresVerification'] == true)) {
        state = AuthState(unverifiedEmail: '${body['email'] ?? email}');
        return;
      }
      state = state.copyWith(loading: false, error: e.message);
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
    }
  }

  /// Open a shop for an account that has none. Returns true when it is open,
  /// at which point the app moves on to the till by itself.
  Future<bool> registerStore({
    required String name,
    required List<String> businessTypes,
    String? phone,
    String? address,
    String? referralCode,
  }) async {
    final session = state.session;
    if (session == null || state.loading) return false;
    state = state.copyWith(loading: true, clearError: true);
    try {
      if (await _repo.isStoreNameTaken(name)) {
        state = state.copyWith(loading: false, error: 'A shop with that name already exists. Choose another.');
        return false;
      }
      final user = await _repo.registerStore(
        name: name,
        businessTypes: businessTypes,
        phone: phone,
        address: address,
        referralCode: referralCode,
      );
      state = AuthState(session: AuthSession(user: user, token: session.token));
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(loading: false, error: e.message);
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
    }
    return false;
  }

  /// Runs the desktop Google OAuth flow (system browser + loopback), exchanges
  /// the resulting Firebase ID token for an app session, and signs the user in.
  /// New accounts are provisioned as a business/staff user so they can sell.
  Future<void> loginWithGoogle() async {
    if (!AppConfig.googleSignInConfigured) {
      state = state.copyWith(
        loading: false,
        error: 'Google sign-in isn\'t configured for this build. '
            'Set GOOGLE_OAUTH_CLIENT_ID (and secret) via --dart-define.',
      );
      return;
    }
    if (state.loading) return;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final idToken = await GoogleSignInDesktop().obtainFirebaseIdToken();
      final session = await _repo.loginWithGoogle(idToken: idToken, role: 'business');
      state = AuthState(session: session);
    } on GoogleSignInException catch (e) {
      state = state.copyWith(loading: false, error: e.message);
    } on ApiException catch (e) {
      state = state.copyWith(loading: false, error: e.message);
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
    }
  }

  /// Register a new account. Registration emails an OTP and returns no session,
  /// so the screen advances to the verification step on success. Returns true
  /// when the account was created and the OTP sent.
  Future<bool> register({
    required String name,
    required String email,
    required String password,
  }) async {
    // Two clicks on Create account would otherwise register twice: the second
    // comes back as "email already in use" on an account that was just made.
    if (state.loading) return false;
    state = state.copyWith(loading: true, clearError: true);
    try {
      await _repo.register(name: name, email: email, password: password);
      state = state.copyWith(loading: false);
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(loading: false, error: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
      return false;
    }
  }

  /// Confirm the email OTP and sign in. Returns true on success.
  Future<bool> verifyRegistration({
    required String email,
    required String emailOtp,
    required String password,
  }) async {
    // The OTP is single-use, so a second click spends it and the first reply
    // is the one that gets refused.
    if (state.loading) return false;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final session = await _repo.verifyRegistration(
        email: email,
        emailOtp: emailOtp,
        password: password,
      );
      state = AuthState(session: session);
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(loading: false, error: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
      return false;
    }
  }

  Future<void> logout() async {
    if (_loggingOut) return;
    _loggingOut = true;
    try {
      await _repo.logout();
      state = const AuthState();
    } finally {
      _loggingOut = false;
    }
  }

  void clear() {
    state = const AuthState();
  }

  void clearError() {
    if (state.error != null) state = state.copyWith(clearError: true);
  }
}

final StateNotifierProvider<AuthController, AuthState> authStateProvider =
    StateNotifierProvider<AuthController, AuthState>((ref) {
  return AuthController(ref.watch(authRepositoryProvider));
});
