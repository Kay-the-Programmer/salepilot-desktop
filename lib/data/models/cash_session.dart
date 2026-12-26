/// The till: a cashier's shift at one cash drawer.
///
/// Kept byte-for-byte identical in the phone app
/// (`salepilot_mobile_v2/lib/features/till/domain/cash_session.dart`) and the
/// Windows till (`salepilot-desktop/lib/data/models/cash_session.dart`), and
/// mirroring the web's `services/cashSession.ts` and `CashDrawerModal.tsx`.
///
/// Everything that decides a number lives on the server: the expected cash,
/// the variance, which sales belong to the shift. This only reads what it
/// says, and adds up a count by note the way the web does.
library;

double _num(Object? v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

double? _numOrNull(Object? v) => v == null ? null : _num(v);

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

String? _text(Object? v) {
  final t = '${v ?? ''}'.trim();
  return t.isEmpty ? null : t;
}

double _round2(double n) => (n * 100).roundToDouble() / 100;

/// Money put into or taken out of the drawer during the shift, or the drawer
/// opened with no sale (which moves no money).
class CashMovement {
  const CashMovement({
    required this.id,
    required this.type,
    required this.amount,
    required this.reason,
    this.createdAt,
  });

  /// `pay_in`, `pay_out` or `no_sale`.
  final String type;
  final String id;
  final double amount;
  final String reason;
  final String? createdAt;

  bool get isNoSale => type == 'no_sale';
  bool get isPayIn => type == 'pay_in';

  factory CashMovement.fromJson(Map<String, dynamic> json) => CashMovement(
    id: '${json['id'] ?? ''}',
    type: '${json['type'] ?? ''}',
    amount: _num(json['amount']),
    reason: '${json['reason'] ?? ''}',
    createdAt: _text(json['createdAt']),
  );
}

/// How one payment method did over the shift.
class TenderTotal {
  const TenderTotal({
    required this.method,
    required this.amount,
    required this.count,
  });

  final String method;
  final double amount;
  final int count;

  factory TenderTotal.fromJson(Map<String, dynamic> json) => TenderTotal(
    method: '${json['method'] ?? ''}',
    amount: _num(json['amount']),
    count: _int(json['count']),
  );
}

class CashSession {
  const CashSession({
    required this.id,
    required this.openedBy,
    required this.openingFloat,
    required this.status,
    this.openedAt,
    this.countedCash,
    this.expectedCash,
    this.variance,
    this.notes,
    this.movements = const [],
    this.sales = 0,
    this.returns = 0,
    this.noSaleOpens = 0,
    this.tenders = const [],
  });

  final String id;
  final String openedBy;
  final String? openedAt;
  final double openingFloat;

  /// `open` or `closed`.
  final String status;
  final double? countedCash;

  /// Null while the shift is open: a count made against a figure you have
  /// just been shown checks nothing. It arrives with the close.
  final double? expectedCash;
  final double? variance;
  final String? notes;
  final List<CashMovement> movements;
  final int sales;
  final int returns;
  final int noSaleOpens;
  final List<TenderTotal> tenders;

  bool get isOpen => status == 'open';

  CashSession withMovements(List<CashMovement> next) => CashSession(
    id: id,
    openedBy: openedBy,
    openedAt: openedAt,
    openingFloat: openingFloat,
    status: status,
    countedCash: countedCash,
    expectedCash: expectedCash,
    variance: variance,
    notes: notes,
    movements: next,
    sales: sales,
    returns: returns,
    noSaleOpens: noSaleOpens,
    tenders: tenders,
  );

  static List<T> _list<T>(Object? raw, T Function(Map<String, dynamic>) f) =>
      raw is List
      ? raw.whereType<Map>().map((m) => f(m.cast<String, dynamic>())).toList()
      : <T>[];

  factory CashSession.fromJson(Map<String, dynamic> json) => CashSession(
    id: '${json['id'] ?? ''}',
    openedBy: '${json['openedBy'] ?? ''}',
    openedAt: _text(json['openedAt']),
    openingFloat: _num(json['openingFloat']),
    status: '${json['status'] ?? 'open'}',
    countedCash: _numOrNull(json['countedCash']),
    expectedCash: _numOrNull(json['expectedCash']),
    variance: _numOrNull(json['variance']),
    notes: _text(json['notes']),
    movements: _list(json['movements'], CashMovement.fromJson),
    sales: _int(json['sales']),
    returns: _int(json['returns']),
    noSaleOpens: _int(json['noSaleOpens']),
    tenders: _list(json['tenders'], TenderTotal.fromJson),
  );
}

/// Notes and coins to count by, largest first. Kwacha by default; the same
/// table as the web's `DENOMINATIONS`.
List<double> denominationsFor(String? currencyCode) =>
    switch ((currencyCode ?? '').toUpperCase()) {
      'USD' => const [100, 50, 20, 10, 5, 1, 0.25, 0.1, 0.05],
      _ => const [100, 50, 20, 10, 5, 2, 1, 0.5],
    };

/// What a count by note comes to. [counts] maps a denomination to how many.
double noteTotal(List<double> denoms, Map<double, int> counts) => _round2(
  denoms.fold<double>(0, (sum, d) => sum + d * (counts[d] ?? 0)),
);

/// The word over a closed till's result: the web's "Drawer balanced",
/// "Over" or "Short".
({String label, bool balanced}) varianceLabel(double? variance) {
  final v = variance ?? 0;
  if (v.abs() < 0.005) return (label: 'Drawer balanced', balanced: true);
  return (label: v > 0 ? 'Over' : 'Short', balanced: false);
}

/// Today's date as the "Not now" key: the start-of-day prompt is offered
/// again tomorrow, as on the web.
String notNowKey(String? storeId) => 'salepilot.till.notNow.${storeId ?? 'store'}';

String dayStamp(DateTime now) =>
    '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
