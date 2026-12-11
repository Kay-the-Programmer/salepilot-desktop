import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/app_notification.dart';
import '../../data/repositories/notifications_repository.dart';
import '../auth/auth_controller.dart';

final Provider<NotificationsRepository> notificationsRepositoryProvider =
    Provider<NotificationsRepository>((ref) {
  return NotificationsRepository(api: ref.watch(apiClientProvider));
});

class NotificationsState {
  const NotificationsState({
    this.notifications = const [],
    this.loading = false,
    this.loadedOnce = false,
    this.arrivalTick = 0,
    this.latestArrival,
  });

  final List<AppNotification> notifications;
  final bool loading;
  /// True after the first successful fetch — separates "still loading" from
  /// "genuinely no notifications" in the panel.
  final bool loadedOnce;
  /// Bumped every time a poll brings in notifications the previous poll didn't
  /// have, so listeners can alert exactly once per batch of new arrivals.
  final int arrivalTick;
  final AppNotification? latestArrival;

  int get unreadCount => notifications.where((n) => !n.isRead).length;

  NotificationsState copyWith({
    List<AppNotification>? notifications,
    bool? loading,
    bool? loadedOnce,
    int? arrivalTick,
    AppNotification? latestArrival,
  }) {
    return NotificationsState(
      notifications: notifications ?? this.notifications,
      loading: loading ?? this.loading,
      loadedOnce: loadedOnce ?? this.loadedOnce,
      arrivalTick: arrivalTick ?? this.arrivalTick,
      latestArrival: latestArrival ?? this.latestArrival,
    );
  }
}

/// Polls the store's notification feed on the same 30s cadence as the web app.
/// Failures are silent (offline POS keeps running); the next tick retries.
class NotificationsController extends StateNotifier<NotificationsState> {
  NotificationsController(this._repo, this._storeId)
      : super(const NotificationsState()) {
    if (_storeId != null && _storeId.isNotEmpty) {
      unawaited(refresh());
      _timer = Timer.periodic(pollInterval, (_) => refresh());
    }
  }

  static const Duration pollInterval = Duration(seconds: 30);

  final NotificationsRepository _repo;
  final String? _storeId;
  Timer? _timer;

  Future<void> refresh() async {
    final storeId = _storeId;
    if (storeId == null || storeId.isEmpty) return;
    try {
      final fetched = await _repo.fetchForStore(storeId);
      if (!mounted) return;
      final knownIds = state.notifications.map((n) => n.id).toSet();
      final fresh = state.loadedOnce
          ? fetched.where((n) => !knownIds.contains(n.id) && !n.isRead).toList()
          : const <AppNotification>[];
      state = state.copyWith(
        notifications: fetched,
        loading: false,
        loadedOnce: true,
        arrivalTick: fresh.isEmpty ? null : state.arrivalTick + 1,
        latestArrival: fresh.isEmpty ? null : fresh.first,
      );
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(loading: false);
    }
  }

  Future<void> markAsRead(String id) async {
    final idx = state.notifications.indexWhere((n) => n.id == id);
    if (idx == -1 || state.notifications[idx].isRead) return;
    // Optimistic: flip locally first so the badge reacts instantly.
    final updated = [...state.notifications];
    updated[idx] = updated[idx].copyWith(isRead: true);
    state = state.copyWith(notifications: updated);
    try {
      await _repo.markAsRead(id);
    } catch (_) {
      // Server didn't get it — the next poll restores the true state.
    }
  }

  Future<void> markAllAsRead() async {
    if (_markingAll) return;
    _markingAll = true;
    try {
      await _markAllAsRead();
    } finally {
      _markingAll = false;
    }
  }

  bool _markingAll = false;

  Future<void> _markAllAsRead() async {
    final unread = state.notifications.where((n) => !n.isRead).toList();
    if (unread.isEmpty) return;
    state = state.copyWith(
      notifications: [
        for (final n in state.notifications) n.copyWith(isRead: true),
      ],
    );
    // Same parallel PATCH fan-out the web app uses.
    await Future.wait(
      unread.map((n) => _repo.markAsRead(n.id).catchError((_) {})),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Rebuilds (and restarts polling) when the signed-in store changes; tears the
/// poller down on logout because the controller is recreated with a null store.
final StateNotifierProvider<NotificationsController, NotificationsState>
    notificationsProvider =
    StateNotifierProvider<NotificationsController, NotificationsState>((ref) {
  final storeId = ref.watch(
    authStateProvider.select((s) => s.session?.user.currentStoreId),
  );
  return NotificationsController(
    ref.watch(notificationsRepositoryProvider),
    storeId,
  );
});
