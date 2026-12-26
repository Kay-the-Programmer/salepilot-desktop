import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/auth_controller.dart';
import '../api/api_client.dart';
import '../models/owing.dart';

final collectRepositoryProvider =
    Provider<CollectRepository>((ref) => CollectRepository(ref.watch(apiClientProvider)));

/// Who owes, and taking their money: the same two calls the web's Collect
/// view and the phone's Collect screen make.
class CollectRepository {
  CollectRepository(this._api);

  final ApiClient _api;

  Future<Owing> owing() async {
    final data = await _api.get('/customers/owing');
    return Owing.fromJson(data is Map ? data.cast<String, dynamic>() : <String, dynamic>{});
  }

  Future<({int applied, double remainingOwed})> receive({
    required String customerId,
    required double amount,
    required String method,
    required List<String> saleIds,
    required DateTime date,
    String? reference,
  }) async {
    final res = await _api.post('/customers/$customerId/payments', body: {
      'amount': amount,
      'method': method,
      'reference': ?(reference == null || reference.trim().isEmpty ? null : reference.trim()),
      'saleIds': saleIds,
      // Midday, so no timezone can move the payment onto another day.
      'date': DateTime(date.year, date.month, date.day, 12).toUtc().toIso8601String(),
    });
    final applied = res is Map ? res['applied'] : null;
    final remaining = res is Map ? res['remainingOwed'] : null;
    return (
      applied: applied is List ? applied.length : 0,
      remainingOwed: remaining is num ? remaining.toDouble() : 0.0,
    );
  }
}
