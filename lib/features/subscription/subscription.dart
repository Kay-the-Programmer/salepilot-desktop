import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_controller.dart';

/// Why the till is locked, so the gate can word itself honestly.
enum LockKind {
  /// Not locked.
  none,

  /// A platform operator suspended or deactivated the store.
  storeSuspended,

  /// The subscription (or trial) lapsed past the grace window — the shop must
  /// pay to carry on.
  subscriptionLapsed,

  /// The server refused this session outright and we could not tell which of
  /// the above it was.
  serverRefused,
}

/// Access state for the till.
///
/// SalePilot is a paid product: there is no free core POS behind the trial any
/// more. A lapsed shop is refused by the backend on every store route
/// (402 SUBSCRIPTION_REQUIRED), so the till must lock too rather than present a
/// register whose every action fails.
enum SubscriptionAccess {
  /// Paid up, in trial, or we simply have no end date to judge by — trade on.
  ok,

  /// Lapsed but inside the grace window, or expiry is days away. Still
  /// trading; warn hard.
  grace,

  /// Past grace, canceled, or the store was suspended — the till is locked.
  blocked,
}

/// Derives access state from the cached store subscription fields so the
/// decision also works offline. Mirrors the backend gate in
/// `s-back/src/middleware/auth.middleware.ts`: locked once
/// `subscription_ends_at + GRACE_DAYS` is in the past.
///
/// ## Why this is safe offline
/// The lock is derived from an absolute DATE, not from a status string, so it
/// does not go stale while the till is offline: `endsAt + graceDays` means the
/// same thing whether it was cached a minute or a week ago, and it is exactly
/// the arithmetic the server does. A till that cannot reach the server
/// therefore reaches the same verdict the server would.
///
/// Two deliberate choices in the other direction:
///  * **Unknown is not locked.** No cached end date (and no blocking status)
///    means trade on. A till must never be bricked by a missing field.
///  * **A failure to reach the server is not a lock.** Only a real 402/403 or a
///    cached date that has definitively passed locks the till; timeouts,
///    DNS failures and 5xx leave the last known state alone.
class SubscriptionInfo {
  const SubscriptionInfo({
    this.status,
    this.endsAt,
    this.plan,
    this.storeStatus,
    this.serverBlockedReason,
  });

  final String? status;
  final DateTime? endsAt;
  final String? plan;

  /// Store lifecycle status (active | inactive | suspended). A superadmin
  /// suspend/deactivate sets this rather than the subscription status, so the
  /// gate must honor it — and because it rides on the cached user, it enforces
  /// suspension even while offline.
  final String? storeStatus;

  /// Set when the server refused this session with a store/subscription block
  /// (403 STORE_INACTIVE / SUBSCRIPTION_CANCELED, or 402 SUBSCRIPTION_REQUIRED).
  final String? serverBlockedReason;

  /// Days a lapsed subscription keeps working before the till is locked.
  /// Must match `GRACE_DAYS` on the server (default 3).
  static const int graceDays = 3;

  /// Warn this many days before expiry while still active — matches the web
  /// client's TrialBanner, which warns for the last three days of the period
  /// and right through the grace days.
  static const int warnWithinDays = 3;

  static const _blockedStatuses = {
    'canceled',
    'cancelled',
    'inactive',
    'suspended',
    'expired',
    'unpaid',
  };

  /// Store lifecycle values that lock the till (superadmin suspend/deactivate).
  static const _blockedStoreStatuses = {'inactive', 'suspended'};

  String get _status => (status ?? '').toLowerCase().trim();

  bool get _storeBlocked =>
      _blockedStoreStatuses.contains((storeStatus ?? '').toLowerCase().trim());

  bool get _expired {
    final e = endsAt;
    return e != null && e.isBefore(DateTime.now());
  }

  /// Same arithmetic as the server: locked once the end date plus the grace
  /// window has passed. With no end
  /// date there is no grace to count, so the status alone decides.
  bool get _expiredBeyondGrace {
    final e = endsAt;
    if (e == null) return _status == 'past_due' || _status == 'past-due';
    return DateTime.now().isAfter(e.add(const Duration(days: graceDays)));
  }

  /// Days until a moment, rounded UP: a period with 1 day and 2 hours left has
  /// "2 days" left to a shopkeeper, and truncation would say 1.
  static int _daysUntil(DateTime when) {
    final secs = when.difference(DateTime.now()).inSeconds;
    return (secs / 86400).ceil();
  }

  /// Days until expiry (negative if past). Large when no end date.
  int get daysLeft {
    final e = endsAt;
    if (e == null) return 1 << 30;
    return _daysUntil(e);
  }

  /// Days remaining in the grace window once expired (0 when none left).
  int get graceDaysLeft {
    final e = endsAt;
    if (e == null) return graceDays;
    final left = _daysUntil(e.add(const Duration(days: graceDays)));
    return left < 0 ? 0 : left;
  }

  bool get _onTrial => _status == 'trial' || _status == 'trialing';

  /// Full-app lockout: the shop cannot trade until something changes. True for
  /// an operator suspension, a live server refusal, or a subscription lapsed
  /// past grace — the backend refuses every store route in all three cases, so
  /// a register would be useless.
  bool get storeHardBlocked => lockKind != LockKind.none;

  /// Why we are locked (for the gate's wording).
  LockKind get lockKind {
    if (_storeBlocked) return LockKind.storeSuspended;
    if (_blockedStatuses.contains(_status) || _expiredBeyondGrace) {
      return LockKind.subscriptionLapsed;
    }
    if (serverBlockedReason != null) {
      // The server said no but the cached fields look fine (e.g. the cache is
      // behind the server, or a plain "store not accessible"). Honor it.
      return LockKind.serverRefused;
    }
    return LockKind.none;
  }

  /// Access level for the till.
  SubscriptionAccess get access {
    if (storeHardBlocked) return SubscriptionAccess.blocked;
    if (_status == 'past_due' || _status == 'past-due') return SubscriptionAccess.grace;
    if (_expired) return SubscriptionAccess.grace;
    if (endsAt != null && daysLeft >= 0 && daysLeft <= warnWithinDays) {
      return SubscriptionAccess.grace;
    }
    return SubscriptionAccess.ok;
  }

  /// Retained for the dashboard's defensive guard. Under the paid-only model a
  /// lapse locks the whole till, so this is simply "not locked".
  bool get premiumUnlocked => access != SubscriptionAccess.blocked;

  /// Whether the persistent warning banner should show: the last
  /// [warnWithinDays] days of the period, and right through the grace days.
  bool get shouldWarn => access == SubscriptionAccess.grace;

  /// Kept for callers that only wanted the pre-expiry heads-up.
  bool get nearingExpiry => shouldWarn && !_expired;

  String get _subject => _onTrial ? 'free trial' : 'subscription';

  /// Operator-facing one-liner about the current state.
  String get message {
    switch (lockKind) {
      case LockKind.storeSuspended:
        return (storeStatus ?? '').toLowerCase().trim() == 'suspended'
            ? 'Your store has been suspended. Please contact support.'
            : 'Your store has been deactivated. Please contact support.';
      case LockKind.subscriptionLapsed:
        return _onTrial
            ? 'Your free trial has ended, so this till cannot ring up sales. '
                'Choose a plan to carry on using SalePilot.'
            : 'Your subscription has expired, so this till cannot ring up sales. '
                'Renew to carry on using SalePilot.';
      case LockKind.serverRefused:
        return serverBlockedReason!;
      case LockKind.none:
        break;
    }
    if (access == SubscriptionAccess.grace) {
      if (_expired) {
        final left = graceDaysLeft;
        return left <= 0
            ? 'Your $_subject has ended — this till locks today. Pay now to keep selling.'
            : 'Your $_subject has ended. This till keeps working for '
                '$left more day${left == 1 ? '' : 's'}, then locks. Pay now to keep selling.';
      }
      final d = daysLeft;
      return d <= 0
          ? 'Your $_subject ends today. Pay now to keep this till selling.'
          : 'Your $_subject ends in $d day${d == 1 ? '' : 's'}. Pay now to keep this till selling.';
    }
    return 'Subscription active.';
  }
}

/// Live subscription/access info derived from the authenticated session.
final subscriptionProvider = Provider<SubscriptionInfo>((ref) {
  final auth = ref.watch(authStateProvider);
  final user = auth.session?.user;
  return SubscriptionInfo(
    status: user?.subscriptionStatus,
    endsAt: user?.subscriptionEndsAtDate,
    plan: user?.subscriptionPlan,
    storeStatus: user?.storeStatus,
    serverBlockedReason: auth.accessBlockedReason,
  );
});
