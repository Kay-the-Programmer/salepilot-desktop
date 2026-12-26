import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/role_scorecard.dart';
import '../auth/auth_controller.dart';
import '../pos/pos_data_controller.dart';
import 'dashboard_controller.dart';

/// One person's own figures at a Windows till.
///
/// Fetched from the server, never computed here, and that is the whole point.
/// This app builds its dashboard from the local database, which is why a
/// cashier could see the shop's profit at all: `/reports/dashboard` refusing
/// them simply dropped the app back to local figures, silently. A scorecard
/// assembled the same way would reproduce the problem — this terminal knows
/// its own sales, not the ones rung up on the web till, another counter, or
/// the online shop, and it has no cashier id on a local sale row to scope by.
///
/// So: the server's answer, or the last one it gave, stamped with when.
final scorecardProvider =
    FutureProvider.autoDispose<ScorecardResult>((ref) async {
  final api = ref.watch(apiClientProvider);
  final prefs = ref.watch(appPrefsProvider);
  final range = ref.watch(dashboardRangeProvider);
  final (start, end) = scorecardRangeDates(
    range,
    dayStartHour: ref.watch(posDataProvider.select((s) => s.settings?.dayStartHour ?? 0)),
  );
  final cacheKey = 'scorecard_cache_${start}_$end';

  try {
    final res = await api.get('/reports/scorecard', query: {
      'startDate': start,
      'endDate': end,
    });
    if (res is! Map) throw StateError('Unexpected scorecard payload');
    final json = res.cast<String, dynamic>();
    await prefs.setRawString(cacheKey, jsonEncode({
      '_cachedAt': DateTime.now().toUtc().toIso8601String(),
      ...json,
    }));
    return ScorecardResult(RoleScorecard.fromJson(json));
  } catch (_) {
    // Offline, or the server could not be reached. Serve the last answer we
    // were given for this period rather than an error — a till is offline
    // often enough that "no figures" would be the usual state.
    final raw = prefs.rawString(cacheKey);
    if (raw == null) {
      throw StateError(
        'Your figures are not saved on this computer yet. '
        'Open this screen once while you have a connection.',
      );
    }
    final json = (jsonDecode(raw) as Map).cast<String, dynamic>();
    return ScorecardResult(
      RoleScorecard.fromJson(json),
      // The stamp is not decoration: someone comparing this against the cash
      // in the drawer has to know whether it is this minute or this morning.
      asOf: DateTime.tryParse('${json['_cachedAt'] ?? ''}')?.toLocal(),
    );
  }
});

/// The scorecard, plus when it was fetched if it came off this computer.
class ScorecardResult {
  const ScorecardResult(this.scorecard, {this.asOf});
  final RoleScorecard scorecard;
  final DateTime? asOf;
  bool get isStale => asOf != null;
}
