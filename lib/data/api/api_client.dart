import 'package:dio/dio.dart';

import '../../core/config.dart';
import '../../core/logger.dart';

class ApiException implements Exception {
  ApiException(this.statusCode, this.message, {this.body});
  final int? statusCode;
  final String message;
  final dynamic body;

  @override
  String toString() => 'ApiException($statusCode): $message';
}

/// What [ApiClient.getIfChanged] came back with.
class VersionedAnswer {
  const VersionedAnswer({this.data, this.version, this.unchanged = false});

  /// The answer itself. Null when [unchanged].
  final dynamic data;

  /// The server's name for this exact answer (its ETag), to send next time.
  /// Null from a server that does not name them.
  final String? version;

  /// The copy already on this device is still what the server has.
  final bool unchanged;
}

typedef TokenProvider = Future<String?> Function();
typedef UnauthorizedHandler = Future<void> Function();
/// Called when the server refuses this session because of the STORE's standing
/// (suspended/deactivated, or an unpaid subscription) rather than the caller's
/// credentials. [code] is the backend's machine-readable code when it sent one
/// (`STORE_INACTIVE`, `SUBSCRIPTION_CANCELED`, `SUBSCRIPTION_REQUIRED`).
typedef ForbiddenHandler = Future<void> Function(String message, {String? code});

class ApiClient {
  ApiClient({
    String? baseUrl,
    required TokenProvider tokenProvider,
    UnauthorizedHandler? onUnauthorized,
    ForbiddenHandler? onForbidden,
  })  : _dio = Dio(BaseOptions(
          baseUrl: baseUrl ?? AppConfig.defaultApiBaseUrl,
          connectTimeout: AppConfig.apiTimeout,
          receiveTimeout: AppConfig.apiTimeout,
          sendTimeout: AppConfig.apiTimeout,
          headers: {'Content-Type': 'application/json'},
          responseType: ResponseType.json,
        )) {
    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) async {
        final token = await tokenProvider();
        if (token != null && token.isNotEmpty) {
          options.headers['Authorization'] = 'Bearer $token';
        }
        log.d('→ ${options.method} ${options.uri}');
        handler.next(options);
      },
      onError: (e, handler) async {
        final status = e.response?.statusCode;
        if (status == 401 && onUnauthorized != null) {
          await onUnauthorized();
        } else if ((status == 403 || status == 402) && onForbidden != null) {
          // Surface store/subscription blocks so the app can gate the UI.
          //
          // 402 matters as much as 403 now: under the paid-only model a lapsed
          // shop is refused on EVERY store route with 402
          // `SUBSCRIPTION_REQUIRED`, and until this the till ignored 402
          // entirely — the cashier just got a string of unexplained failures.
          // Capacity refusals (402 `PLAN_LIMIT`) are deliberately NOT a gate:
          // they mean "this one action exceeds your tier", not "stop trading".
          final body = e.response?.data;
          final msg = (body is Map && body['message'] is String)
              ? body['message'] as String
              : 'Access denied';
          final code = (body is Map && body['code'] is String) ? body['code'] as String : null;
          if (status != 402 || code == 'SUBSCRIPTION_REQUIRED') {
            await onForbidden(msg, code: code);
          }
        }
        handler.next(e);
      },
    ));
  }

  final Dio _dio;

  String get baseUrl => _dio.options.baseUrl;
  set baseUrl(String url) => _dio.options.baseUrl = url;

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    try {
      final res = await _dio.get(path, queryParameters: query);
      return res.data;
    } on DioException catch (e) {
      throw _wrap(e);
    }
  }

  /// [get], unless the answer is still the one named [version], in which case
  /// the server says so without reading or sending it again.
  Future<VersionedAnswer> getIfChanged(String path, {String? version}) async {
    try {
      final res = await _dio.get(
        path,
        options: Options(
          headers: version == null ? null : {'If-None-Match': version},
          validateStatus: (status) =>
              status != null &&
              ((status >= 200 && status < 300) || (status == 304 && version != null)),
        ),
      );
      if (res.statusCode == 304) return const VersionedAnswer(unchanged: true);
      return VersionedAnswer(data: res.data, version: res.headers['etag']?.first);
    } on DioException catch (e) {
      throw _wrap(e);
    }
  }

  Future<dynamic> post(String path, {Object? body, Map<String, String>? headers}) async {
    try {
      final res = await _dio.post(path, data: body, options: Options(headers: headers));
      return res.data;
    } on DioException catch (e) {
      throw _wrap(e);
    }
  }

  Future<dynamic> put(String path, {Object? body, Map<String, String>? headers}) async {
    try {
      final res = await _dio.put(path, data: body, options: Options(headers: headers));
      return res.data;
    } on DioException catch (e) {
      throw _wrap(e);
    }
  }

  Future<dynamic> patch(String path, {Object? body, Map<String, String>? headers}) async {
    try {
      final res = await _dio.patch(path, data: body, options: Options(headers: headers));
      return res.data;
    } on DioException catch (e) {
      throw _wrap(e);
    }
  }

  Future<dynamic> delete(String path, {Object? body, Map<String, String>? headers}) async {
    try {
      final res = await _dio.delete(path, data: body, options: Options(headers: headers));
      return res.data;
    } on DioException catch (e) {
      throw _wrap(e);
    }
  }

  ApiException _wrap(DioException e) {
    final status = e.response?.statusCode;
    final body = e.response?.data;
    String message = e.message ?? 'Network error';
    if (body is Map && body['message'] is String) {
      message = body['message'] as String;
    } else if (body is Map && body['error'] is String) {
      message = body['error'] as String;
    } else if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      message = 'Request timed out';
    } else if (e.type == DioExceptionType.connectionError) {
      message = 'Cannot reach server';
    }
    return ApiException(status, message, body: body);
  }
}
