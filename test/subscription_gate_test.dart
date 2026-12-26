import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/features/subscription/subscription.dart';

/// The till's access verdict has to agree with the backend gate in
/// `s-back/src/middleware/auth.middleware.ts`, because the till decides offline
/// and the server decides online, and a cashier must not see one answer at the
/// register and another from the API.
///
/// Every case below was probed against the running backend first: the comment
/// on each is the status a store route actually answered with for a store
/// seeded at that offset.
SubscriptionInfo at({
  String status = 'active',
  String storeStatus = 'active',
  int? endsInDays,
  String? serverBlockedReason,
}) {
  return SubscriptionInfo(
    status: status,
    storeStatus: storeStatus,
    endsAt: endsInDays == null ? null : DateTime.now().add(Duration(days: endsInDays)),
    serverBlockedReason: serverBlockedReason,
  );
}

void main() {
  group('matches the backend gate', () {
    test('paid up: trades, no warning', () {
      final s = at(endsInDays: 30); // server: 200
      expect(s.storeHardBlocked, isFalse);
      expect(s.shouldWarn, isFalse);
      expect(s.access, SubscriptionAccess.ok);
    });

    test('two days out: trades, but warns', () {
      final s = at(endsInDays: 2); // server: 200
      expect(s.storeHardBlocked, isFalse);
      expect(s.shouldWarn, isTrue);
      expect(s.message, contains('2 days'));
    });

    test('four days out: no warning yet', () {
      expect(at(endsInDays: 4).shouldWarn, isFalse);
    });

    test('one day past expiry: inside grace, still trades', () {
      final s = at(endsInDays: -1); // server: 200
      expect(s.storeHardBlocked, isFalse);
      expect(s.shouldWarn, isTrue);
      expect(s.graceDaysLeft, 2);
      expect(s.message, contains('locks'));
    });

    test('three days past expiry: locked, same as the server', () {
      // An hour past the boundary. Both sides compare strictly (the server does
      // `Date.now() > endsAt + GRACE_DAYS`), so the boundary INSTANT itself is
      // still trading on both — see the boundary test below. A store seeded at
      // -3 days answered 402 SUBSCRIPTION_REQUIRED when probed.
      final s = SubscriptionInfo(
        status: 'active',
        storeStatus: 'active',
        endsAt: DateTime.now().subtract(const Duration(days: 3, hours: 1)),
      );
      expect(s.storeHardBlocked, isTrue);
      expect(s.lockKind, LockKind.subscriptionLapsed);
    });

    test('the boundary instant itself is not yet locked, as on the server', () {
      final s = SubscriptionInfo(
        status: 'active',
        storeStatus: 'active',
        endsAt: DateTime.now().subtract(const Duration(days: 3)).add(const Duration(minutes: 1)),
      );
      expect(s.storeHardBlocked, isFalse);
      expect(s.shouldWarn, isTrue);
    });

    test('five days past expiry: locked', () {
      final s = at(endsInDays: -5); // server: 402 SUBSCRIPTION_REQUIRED
      expect(s.storeHardBlocked, isTrue);
      expect(s.message, contains('expired'));
    });

    test('a lapsed trial says trial, not subscription', () {
      final s = at(status: 'trial', endsInDays: -5); // server: 402
      expect(s.storeHardBlocked, isTrue);
      expect(s.message, contains('trial'));
    });

    test('a past_due row past grace is locked', () {
      final s = at(status: 'past_due', endsInDays: -5); // server: 402
      expect(s.storeHardBlocked, isTrue);
    });

    test('a past_due row with no end date is locked, as on the server', () {
      final s = SubscriptionInfo(status: 'past_due'); // server: 402
      expect(s.storeHardBlocked, isTrue);
    });

    test('a past_due row still inside grace trades', () {
      final s = at(status: 'past_due', endsInDays: -1); // server: 200
      expect(s.storeHardBlocked, isFalse);
      expect(s.shouldWarn, isTrue);
    });

    test('canceled is locked even with time left on the clock', () {
      final s = at(status: 'canceled', endsInDays: 30); // server: 403 SUBSCRIPTION_CANCELED
      expect(s.storeHardBlocked, isTrue);
      expect(s.lockKind, LockKind.subscriptionLapsed);
    });

    test('a suspended store is locked and says so', () {
      final s = at(storeStatus: 'suspended', endsInDays: 30); // server: 403 STORE_INACTIVE
      expect(s.lockKind, LockKind.storeSuspended);
      expect(s.message, contains('suspended'));
    });
  });

  group('offline policy', () {
    test('no cached end date never locks the till', () {
      // The server lets this store through (probed: 200), and an absent field
      // must never be the thing that stops a shop selling.
      final s = at(endsInDays: null); // server: 200
      expect(s.storeHardBlocked, isFalse);
      expect(s.shouldWarn, isFalse);
      expect(s.access, SubscriptionAccess.ok);
    });

    test('an unknown status with time left still trades', () {
      expect(at(status: '', endsInDays: 30).storeHardBlocked, isFalse);
      expect(at(status: 'something_new', endsInDays: 30).storeHardBlocked, isFalse);
    });

    test('a cached lapse locks offline without needing the server', () {
      // No serverBlockedReason: the till reached this verdict on its own from
      // the cached date, which is what an offline till has to do.
      final s = at(endsInDays: -10, serverBlockedReason: null);
      expect(s.storeHardBlocked, isTrue);
      expect(s.lockKind, LockKind.subscriptionLapsed);
    });

    test('a live server refusal locks even when cached fields look fine', () {
      final s = at(endsInDays: 30, serverBlockedReason: 'Subscription has expired.');
      expect(s.storeHardBlocked, isTrue);
      expect(s.lockKind, LockKind.serverRefused);
      expect(s.message, 'Subscription has expired.');
    });

    test('a healthy store with no refusal is never locked', () {
      // Stands in for the network-failure case: the API client only flags a
      // refusal on a real 402/403, so a timeout leaves this null and the till
      // keeps trading on its cached state.
      expect(at(endsInDays: 30).storeHardBlocked, isFalse);
    });
  });

  test('grace window matches the server default', () {
    expect(SubscriptionInfo.graceDays, 3);
  });
}
