import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/auth_controller.dart';
import '../api/api_client.dart';
import '../models/cash_session.dart';

final tillRepositoryProvider =
    Provider<TillRepository>((ref) => TillRepository(ref.watch(apiClientProvider)));

/// The till over `/cash-sessions`: the same calls the web's
/// `services/cashSession.ts` and the phone's `TillRepository` make. Never
/// queued offline — a shift is counted against the server's figures.
class TillRepository {
  TillRepository(this._api);

  final ApiClient _api;

  Map<String, dynamic> _map(Object? v) =>
      v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};

  Future<CashSession?> current() async {
    final data = await _api.get('/cash-sessions/current');
    if (data is Map && data['id'] != null) return CashSession.fromJson(_map(data));
    return null;
  }

  Future<double?> lastFloat() async {
    final data = await _api.get('/cash-sessions', query: {'limit': 1});
    if (data is List && data.isNotEmpty) {
      return CashSession.fromJson(_map(data.first)).openingFloat;
    }
    return null;
  }

  Future<CashSession> open(double openingFloat) async => CashSession.fromJson(
        _map(await _api.post('/cash-sessions', body: {'openingFloat': openingFloat})),
      );

  Future<List<CashMovement>> addMovement(
    String sessionId, {
    required String type,
    required double amount,
    required String reason,
    String? overrideId,
  }) async {
    final res = _map(await _api.post('/cash-sessions/$sessionId/movements', body: {
      'type': type,
      'amount': amount,
      'reason': reason,
      'overrideId': ?overrideId,
    }));
    final raw = res['movements'];
    return raw is List
        ? raw.whereType<Map>().map((m) => CashMovement.fromJson(m.cast<String, dynamic>())).toList()
        : const [];
  }

  Future<void> recordNoSale(String sessionId, {String? reason, String? overrideId}) =>
      _api.post('/cash-sessions/$sessionId/no-sale',
          body: {'reason': ?reason, 'overrideId': ?overrideId});

  Future<CashSession> close(String sessionId, double countedCash, {String? notes}) async =>
      CashSession.fromJson(_map(await _api.post('/cash-sessions/$sessionId/close',
          body: {'countedCash': countedCash, 'notes': ?notes})));
}

/// Whether this cashier has a till open; null while unknown.
final tillOpenProvider = FutureProvider.autoDispose<bool?>((ref) async {
  try {
    return (await ref.read(tillRepositoryProvider).current()) != null;
  } catch (_) {
    return null;
  }
});
