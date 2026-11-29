import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/auth_controller.dart';
import '../api/api_client.dart';

/// Manager approvals.
///
/// The till never decides whether an approval is needed — the server refuses
/// the action and says so, and this is how the answer is fetched. Duplicating
/// the limits here would mean a till could be talked out of enforcing them,
/// and two places to change when a shop moves its threshold.
///
/// Mirrors `salepilot/services/overrides.ts` in the web client. The one
/// difference is why [OverrideThresholds] is read at all on a till: desktop is
/// offline-first, so a sale the server would refuse must be stopped at the
/// counter while the cashier can still fetch a manager, not discovered on a
/// sync hours later with the customer long gone.
enum OverrideAction { discount, refund, payOut, noSale }

extension OverrideActionWire on OverrideAction {
  String get wireValue => switch (this) {
    OverrideAction.discount => 'discount',
    OverrideAction.refund => 'refund',
    OverrideAction.payOut => 'pay_out',
    OverrideAction.noSale => 'no_sale',
  };

  /// How the action reads to a cashier being told what to go and ask for.
  String get label => switch (this) {
    OverrideAction.discount => 'this discount',
    OverrideAction.refund => 'this refund',
    OverrideAction.payOut => 'this pay-out',
    OverrideAction.noSale => 'opening the drawer',
  };
}

OverrideAction? overrideActionFrom(Object? value) =>
    switch ('$value'.trim().toLowerCase()) {
      'discount' => OverrideAction.discount,
      'refund' => OverrideAction.refund,
      'pay_out' || 'payout' => OverrideAction.payOut,
      'no_sale' || 'nosale' => OverrideAction.noSale,
      _ => null,
    };

/// What this store asks a manager about. A null limit means the action is never
/// gated; [noSale] is a flag rather than a figure because opening the drawer has
/// no amount.
class OverrideThresholds {
  const OverrideThresholds({
    this.discountPercent,
    this.refundAmount,
    this.payOutAmount,
    this.noSale,
    this.selfAuthorizes = false,
    this.known = false,
  });

  final double? discountPercent;
  final double? refundAmount;
  final double? payOutAmount;
  final bool? noSale;

  /// This user may do these things unaided, so they are never prompted.
  final bool selfAuthorizes;

  /// Did these limits actually come from the server?
  ///
  /// False means "we have not been told" — a till that opened with no
  /// connection. It is kept apart from a store that genuinely gates nothing,
  /// because the first should be asked again before the next discounted sale
  /// and the second should not be asked again at all.
  final bool known;

  /// Nothing known yet. Deliberately gates nothing: a till that cannot reach
  /// the server must keep trading, and the server is still the one that
  /// refuses. The preflight is a courtesy to the cashier, never the control.
  static const unknown = OverrideThresholds();

  factory OverrideThresholds.fromJson(Map<String, dynamic> json) {
    double? num_(Object? v) {
      if (v == null) return null;
      if (v is num) return v.toDouble();
      return double.tryParse(v.toString());
    }

    return OverrideThresholds(
      discountPercent: num_(json['discountPercent']),
      refundAmount: num_(json['refundAmount']),
      payOutAmount: num_(json['payOutAmount']),
      noSale: json['noSale'] == null ? null : json['noSale'] == true,
      selfAuthorizes: json['selfAuthorizes'] == true,
      known: true,
    );
  }

  /// Does [amount] of [action] need a manager? Mirrors `requiresOverride` in
  /// `s-back/src/services/override-rules.ts`.
  ///
  /// "At or above", not "above": a shop that gates discounts at 10% means a
  /// tenth off is already the manager's decision, and the server reads it that
  /// way. A till using `>` here waved through the exact-limit discount the
  /// server then refused — the sale completed at the counter and died on the
  /// next sync, which is the failure this preflight exists to prevent.
  ///
  /// A zero amount is never gated, whatever the limit, so a shop that gates
  /// discounts at 0 (meaning "every discount") does not find a PIN prompt in
  /// front of its undiscounted sales.
  bool requires(OverrideAction action, double amount) {
    if (selfAuthorizes) return false;
    bool gatedAt(double? limit) =>
        limit != null && amount > 0 && amount >= limit;
    return switch (action) {
      OverrideAction.discount => gatedAt(discountPercent),
      OverrideAction.refund => gatedAt(refundAmount),
      OverrideAction.payOut => gatedAt(payOutAmount),
      OverrideAction.noSale => noSale == true,
    };
  }
}

/// The discount percentage the server gates on.
///
/// Mirrors `discountPercentOf` in `s-back/src/services/override-rules.ts`, and
/// must be given the same two figures the server uses: the discount AS SENT ON
/// THE SALE (ex-tax, from the tax engine) over the GROSS cart subtotal. Reading
/// the percentage off the till's own discount box instead would disagree with
/// the server for any store quoting tax-inclusive prices — and the whole point
/// of asking before the sale is that the answer matches.
double discountPercentOf(double discount, double grossSubtotal) {
  if (!discount.isFinite || !grossSubtotal.isFinite) return 0;
  if (grossSubtotal <= 0) return discount > 0 ? 100 : 0;
  final capped = discount.clamp(0, grossSubtotal).toDouble();
  return ((capped / grossSubtotal) * 100 * 100 + 1e-9).round() / 100;
}

/// A single-use authorisation. Spent by passing [id] on the guarded call.
class GrantedOverride {
  const GrantedOverride({
    required this.id,
    required this.authorizedBy,
    this.expiresAt,
  });

  final String id;
  final String authorizedBy;
  final String? expiresAt;

  factory GrantedOverride.fromJson(Map<String, dynamic> json) =>
      GrantedOverride(
        id: (json['id'] ?? '').toString(),
        authorizedBy: (json['authorizedBy'] ?? 'a manager').toString(),
        expiresAt: json['expiresAt']?.toString(),
      );
}

/// What the server was refusing, when it refuses for want of an approval.
///
/// Returns null for every other kind of failure, so callers can tell "fetch a
/// manager" apart from "something broke" — which matters most in the sync
/// queue, where the two outcomes need opposite handling.
({OverrideAction action, double amount})? overrideRequestFrom(Object? error) {
  if (error is! ApiException || error.statusCode != 403) return null;
  final body = error.body;
  if (body is! Map) return null;
  final action = overrideActionFrom(body['requiresOverride']);
  if (action == null) return null;
  final raw = body['amount'];
  final amount = raw is num
      ? raw.toDouble()
      : double.tryParse('${raw ?? 0}') ?? 0;
  return (action: action, amount: amount);
}

class OverridesRepository {
  OverridesRepository({required this.api});

  final ApiClient api;

  /// What this store asks a manager about.
  Future<OverrideThresholds> fetchThresholds() async {
    final res = await api.get('/overrides');
    if (res is Map) {
      return OverrideThresholds.fromJson(Map<String, dynamic>.from(res));
    }
    return OverrideThresholds.unknown;
  }

  /// Ask a manager to allow one thing.
  ///
  /// The amount is sent so it can be bound into the approval: a manager
  /// allowing 20% off has not allowed 90%, and the server rechecks the ceiling
  /// when the code is spent.
  Future<GrantedOverride> authorize({
    required OverrideAction action,
    required String pin,
    double? amount,
    String? reason,
  }) async {
    final res = await api.post(
      '/overrides',
      body: {
        'action': action.wireValue,
        'amount': ?amount,
        'pin': pin,
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      },
    );
    if (res is Map) {
      return GrantedOverride.fromJson(Map<String, dynamic>.from(res));
    }
    throw ApiException(null, 'The approval did not come back.');
  }
}

final overridesRepositoryProvider = Provider<OverridesRepository>((ref) {
  return OverridesRepository(api: ref.watch(apiClientProvider));
});

/// The store's approval limits, fetched once when the till opens.
///
/// A failure resolves to [OverrideThresholds.unknown] rather than throwing: not
/// knowing the limits must never stop a till selling, and the server still
/// refuses what it refuses.
final overrideThresholdsProvider = FutureProvider<OverrideThresholds>((
  ref,
) async {
  try {
    return await ref.read(overridesRepositoryProvider).fetchThresholds();
  } catch (_) {
    return OverrideThresholds.unknown;
  }
});
