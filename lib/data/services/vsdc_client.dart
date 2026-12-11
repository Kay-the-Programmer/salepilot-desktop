import 'package:dio/dio.dart';

import '../../core/logger.dart';

/// What the VSDC said, or why it said nothing.
///
/// The distinction is the whole point of this class. A VSDC that REFUSES a
/// filing is telling us the invoice is wrong, and sending it again will be
/// refused identically forever. A VSDC that cannot be REACHED is telling us
/// nothing at all about the invoice — the counter PC is off, or Java is not
/// running — and the filing must be kept and tried again. Collapsing the two
/// into one "failed" is how a shop either retries a malformed invoice until
/// the end of time, or abandons a perfectly good one.
class VsdcAnswer {
  const VsdcAnswer.answered({
    required this.resultCd,
    required this.resultMsg,
    this.data,
  }) : transportError = null;

  const VsdcAnswer.unreachable(String reason)
      : resultCd = '',
        resultMsg = '',
        data = null,
        transportError = reason;

  /// ZRA's three-digit result code. `000` is success.
  final String resultCd;
  final String resultMsg;
  final Map<String, dynamic>? data;

  /// Set only when the VSDC could not be reached at all.
  final String? transportError;

  bool get unreachable => transportError != null;
  bool get ok => transportError == null && resultCd == '000';
}

/// The counter's VSDC, over plain local HTTP.
///
/// Deliberately its own Dio, NOT the app's [ApiClient]:
///
///  - the SalePilot session token must never leave for a third-party process,
///    not even one on this machine. ApiClient attaches it to every request.
///  - the VSDC is `http://localhost:8080/...` and must stay that way.
///    AppPrefs.normalizeApiBaseUrl upgrades http to https for anything that
///    isn't a private host, and an https request to a plain-HTTP Tomcat fails
///    in a way that reads like the VSDC being broken.
///  - a VSDC relays to ZRA before answering, so it is slower than our own API
///    and gets its own, longer, timeout.
class VsdcClient {
  VsdcClient({Dio? dio, Duration timeout = const Duration(seconds: 45)})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              sendTimeout: timeout,
              receiveTimeout: timeout,
              headers: {'Content-Type': 'application/json'},
              responseType: ResponseType.json,
              // Let every status through: the VSDC answers some refusals with
              // a non-2xx AND a usable `resultCd` body, which is an answer, not
              // a transport failure.
              validateStatus: (_) => true,
            )),
        _timeout = timeout;

  final Dio _dio;
  final Duration _timeout;

  /// Post one request to the VSDC and read its envelope.
  Future<VsdcAnswer> post(String url, Map<String, dynamic> body) async {
    try {
      final res = await _dio.post<dynamic>(url, data: body);
      final envelope = _asMap(res.data);
      if (envelope == null) {
        // An answer arrived but it is not a VSDC envelope — usually Tomcat's
        // own HTML error page, which means the path is wrong rather than the
        // invoice. Treated as unreachable so it is retried once the address is
        // fixed, instead of marking the sale permanently rejected.
        return VsdcAnswer.unreachable(
          'the VSDC answered with something that is not a Smart Invoice reply '
          '(HTTP ${res.statusCode}) — check the VSDC address',
        );
      }
      return VsdcAnswer.answered(
        resultCd: '${envelope['resultCd'] ?? ''}',
        resultMsg: '${envelope['resultMsg'] ?? ''}',
        data: _asMap(envelope['data']),
      );
    } on DioException catch (e) {
      return VsdcAnswer.unreachable(_describe(e));
    } catch (e) {
      return VsdcAnswer.unreachable('$e');
    }
  }

  /// Whether anything is listening where the VSDC should be.
  ///
  /// Any HTTP answer at all counts, a 404 included: Tomcat replying at all
  /// proves the port is open and Java is up, which is the question being asked.
  /// This is a GET on purpose — a probe must not be able to file, cancel or
  /// register anything.
  Future<bool> reachable(String baseUrl) async {
    try {
      await _dio.get<dynamic>(
        baseUrl,
        options: Options(
          receiveTimeout: const Duration(seconds: 5),
          sendTimeout: const Duration(seconds: 5),
        ),
      );
      return true;
    } on DioException catch (e) {
      // A response of any shape means something is there.
      if (e.response != null) return true;
      log.d('VSDC not reachable at $baseUrl: ${e.type.name}');
      return false;
    } catch (_) {
      return false;
    }
  }

  static Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return value.cast<String, dynamic>();
    return null;
  }

  String _describe(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionError:
        return 'nothing answered on the VSDC address — is the Smart Invoice '
            'device running on this computer?';
      case DioExceptionType.connectionTimeout:
        return 'the VSDC did not accept the connection within '
            '${_dio.options.connectTimeout?.inSeconds ?? 8} seconds';
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return 'the VSDC did not answer within ${_timeout.inSeconds} seconds';
      default:
        return e.message ?? e.type.name;
    }
  }
}
