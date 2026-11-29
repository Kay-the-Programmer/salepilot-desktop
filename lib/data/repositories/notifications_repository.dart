import '../api/api_client.dart';
import '../models/app_notification.dart';

class NotificationsRepository {
  NotificationsRepository({required this.api});

  final ApiClient api;

  /// Fetch all notifications visible to the current user for [storeId]
  /// (user-specific + store broadcasts + system-wide), newest first.
  Future<List<AppNotification>> fetchForStore(String storeId) async {
    final res = await api.get('/notifications/stores/$storeId');
    if (res is! List) return const [];
    return res
        .whereType<Map>()
        .map((m) => AppNotification.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<void> markAsRead(String id) async {
    await api.patch('/notifications/$id/read', body: const {});
  }
}
