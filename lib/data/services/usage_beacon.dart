import 'dart:async';

import '../api/api_client.dart';

/// Tells the server a shop opened a part of the app, so Super Admin can see
/// what is used. The web sends the same (`usageBeacon.ts`), under the same
/// names. Only the name goes: no page content, no ids, no search text.
class UsageBeacon {
  UsageBeacon({required this.api, DateTime Function()? now}) : _now = now ?? DateTime.now;

  final ApiClient api;
  final DateTime Function() _now;
  final _sentAt = <String, DateTime>{};

  /// Going back and forth between two screens is one visit, not ten.
  static const repeatWindow = Duration(minutes: 5);

  /// Straight to the network and never queued: a missed count is fine, a
  /// backlog of them ahead of the shop's sales is not.
  void opened(String app) {
    final now = _now();
    final last = _sentAt[app];
    if (last != null && now.difference(last) < repeatWindow) return;
    _sentAt[app] = now;
    unawaited(_send(app));
  }

  Future<void> _send(String app) async {
    try {
      await api.post('/analytics/app-open', body: {'app': app, 'client': 'windows'});
    } catch (_) {
      // Counting is never worth an error on the screen.
    }
  }
}
