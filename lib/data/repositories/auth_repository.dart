import 'dart:convert';

import '../api/api_client.dart';
import '../models/user.dart';
import '../storage/secure_store.dart';

class AuthSession {
  AuthSession({required this.user, required this.token});
  final AppUser user;
  final String token;
}

class AuthRepository {
  AuthRepository({required this.api, required this.store});

  final ApiClient api;
  final SecureStore store;

  Future<AuthSession> login({required String email, required String password}) async {
    final res = await api.post('/auth/login', body: {'email': email, 'password': password});
    if (res is! Map) {
      throw ApiException(null, 'Unexpected login response');
    }
    final map = Map<String, dynamic>.from(res);
    final token = map['token']?.toString();
    if (token == null || token.isEmpty) {
      throw ApiException(null, 'Invalid login response');
    }
    // The backend returns a flattened camelCase user with `token` embedded
    // (same shape as /auth/google). Tolerate a nested {token, user} too.
    final userJson = map['user'] is Map
        ? Map<String, dynamic>.from(map['user'] as Map)
        : map;
    final user = AppUser.fromJson(userJson);
    await store.writeToken(token);
    await store.writeUserJson(jsonEncode(user.toJson()));
    return AuthSession(user: user, token: token);
  }

  /// Exchange a Firebase ID token (from the desktop Google flow) for an app
  /// session. The backend's POST /auth/google returns a flattened camelCase
  /// user with the app token embedded as `token` (not `{token, user}` like
  /// /auth/login), so parse it from the single object.
  Future<AuthSession> loginWithGoogle({required String idToken, String? role}) async {
    final res = await api.post('/auth/google', body: {
      'idToken': idToken,
      'role': ?role,
    });
    if (res is! Map) {
      throw ApiException(null, 'Unexpected Google login response');
    }
    final map = Map<String, dynamic>.from(res);
    final token = map['token']?.toString();
    if (token == null || token.isEmpty) {
      throw ApiException(null, 'Invalid Google login response');
    }
    final user = AppUser.fromJson(map);
    await store.writeToken(token);
    await store.writeUserJson(jsonEncode(user.toJson()));
    return AuthSession(user: user, token: token);
  }

  /// Register a new account. The backend creates the user (role: staff) and
  /// emails a verification OTP — it does NOT return a session, so the caller
  /// must collect the OTP via [verifyRegistration]. Throws [ApiException] on
  /// failure (e.g. 409 user already exists).
  Future<void> register({
    required String name,
    required String email,
    required String password,
  }) async {
    await api.post('/auth/register', body: {
      'name': name,
      'email': email,
      'password': password,
    });
  }

  /// Confirm the email OTP, then sign in. The verify endpoint returns no token,
  /// so we follow it with a normal login to obtain the session.
  Future<AuthSession> verifyRegistration({
    required String email,
    required String emailOtp,
    required String password,
  }) async {
    await api.post('/auth/verify-registration', body: {
      'email': email,
      'emailOtp': emailOtp,
    });
    return login(email: email, password: password);
  }

  /// Email a fresh code to an address that has not been verified yet.
  Future<void> resendVerification(String email) =>
      api.post('/auth/resend-verification', body: {'email': email});

  /// Email a link for choosing a new password. The link opens the website,
  /// which is where the new password is typed.
  Future<void> forgotPassword(String email) =>
      api.post('/auth/forgot-password', body: {'email': email});

  Future<bool> isStoreNameTaken(String name) async {
    try {
      final res = await api.get('/stores/check-name', query: {'name': name});
      return res is Map && res['exists'] == true;
    } on ApiException {
      // Only a courtesy check: registering refuses a taken name anyway.
      return false;
    }
  }

  /// Open this account's shop. The server makes the account its owner and
  /// starts the free trial, so the profile is re-read straight after.
  Future<AppUser> registerStore({
    required String name,
    required List<String> businessTypes,
    String? phone,
    String? address,
    String? referralCode,
  }) async {
    String? given(String? v) => (v == null || v.trim().isEmpty) ? null : v.trim();
    await api.post('/stores/register', body: {
      'name': name,
      'businessTypes': businessTypes,
      'phone': ?given(phone),
      'address': ?given(address),
      'referralCode': ?given(referralCode)?.toUpperCase(),
    });
    return refreshMe();
  }

  Future<AuthSession?> restoreSession() async {
    final token = await store.readToken();
    final userRaw = await store.readUserJson();
    if (token == null || token.isEmpty || userRaw == null) return null;
    try {
      final user = AppUser.fromJson(jsonDecode(userRaw) as Map<String, dynamic>);
      return AuthSession(user: user, token: token);
    } catch (_) {
      await store.clearAuth();
      return null;
    }
  }

  Future<AppUser> fetchMe() async {
    final res = await api.get('/auth/me');
    if (res is! Map) {
      throw ApiException(null, 'Unexpected /auth/me response');
    }
    return AppUser.fromJson(Map<String, dynamic>.from(res));
  }

  /// Re-fetch the current user (incl. subscription fields) and refresh the
  /// cached copy so offline access decisions use the latest known state.
  Future<AppUser> refreshMe() async {
    final token = await store.readToken();
    final user = await fetchMe();
    // Not if somebody signed out or in while the server was answering.
    if (await store.readToken() == token) {
      await store.writeUserJson(jsonEncode(user.toJson()));
    }
    return user;
  }

  Future<void> logout() => store.clearAuth();
}
