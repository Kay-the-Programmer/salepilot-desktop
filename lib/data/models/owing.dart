/// Collect: who owes the shop, and how a payment is shared across what they
/// owe.
///
/// Kept byte-for-byte identical in the phone app
/// (`salepilot_mobile_v2/lib/features/customers/domain/owing.dart`) and the
/// Windows till (`salepilot-desktop/lib/data/models/owing.dart`). Mirrors the
/// web's `components/sales/collectModel.ts` and the allocation in
/// `components/accounting/settlement.ts`, which is also what the server does
/// with `POST /customers/:id/payments`: oldest due date first.
library;

double _num(Object? v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

double _round2(double n) => (n * 100).roundToDouble() / 100;

String? _text(Object? v) {
  final t = '${v ?? ''}'.trim();
  return t.isEmpty ? null : t;
}

class OwingInvoice {
  const OwingInvoice({
    required this.saleId,
    required this.soldAt,
    required this.dueOn,
    required this.total,
    required this.owed,
    this.dueDate,
  });

  final String saleId;
  final String soldAt;

  /// The day it falls due (`YYYY-MM-DD`), the shop's terms when undated.
  final String dueOn;
  final String? dueDate;
  final double total;
  final double owed;

  factory OwingInvoice.fromJson(Map<String, dynamic> json) => OwingInvoice(
    saleId: '${json['saleId'] ?? ''}',
    soldAt: '${json['soldAt'] ?? ''}',
    dueOn: '${json['dueOn'] ?? ''}',
    dueDate: _text(json['dueDate']),
    total: _num(json['total']),
    owed: _num(json['owed']),
  );
}

class OwingCustomer {
  const OwingCustomer({
    required this.customerId,
    required this.name,
    required this.phone,
    required this.owed,
    required this.dueOn,
    required this.invoices,
  });

  final String customerId;
  final String name;
  final String phone;
  final double owed;
  final String dueOn;

  /// Oldest due date first, as the server sends them.
  final List<OwingInvoice> invoices;

  factory OwingCustomer.fromJson(Map<String, dynamic> json) => OwingCustomer(
    customerId: '${json['customerId'] ?? ''}',
    name: '${json['name'] ?? ''}',
    phone: '${json['phone'] ?? ''}',
    owed: _num(json['owed']),
    dueOn: '${json['dueOn'] ?? ''}',
    invoices: json['invoices'] is List
        ? (json['invoices'] as List)
              .whereType<Map>()
              .map((m) => OwingInvoice.fromJson(m.cast<String, dynamic>()))
              .toList()
        : const [],
  );
}

/// `GET /customers/owing`. [today] is the shop's day, not this device's.
class Owing {
  const Owing({
    required this.today,
    required this.remindersOn,
    required this.customers,
  });

  final String today;
  final bool remindersOn;
  final List<OwingCustomer> customers;

  factory Owing.fromJson(Map<String, dynamic> json) => Owing(
    today: '${json['today'] ?? ''}',
    remindersOn: json['remindersOn'] == true,
    customers: json['customers'] is List
        ? (json['customers'] as List)
              .whereType<Map>()
              .map((m) => OwingCustomer.fromJson(m.cast<String, dynamic>()))
              .toList()
        : const [],
  );
}

DateTime? _day(String ymd) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(ymd);
  if (m == null) return null;
  return DateTime.utc(
    int.parse(m.group(1)!),
    int.parse(m.group(2)!),
    int.parse(m.group(3)!),
  );
}

/// Whole days from [from] to [to].
int? daysBetween(String from, String to) {
  final a = _day(from), b = _day(to);
  if (a == null || b == null) return null;
  return b.difference(a).inDays;
}

/// "3 days overdue", "Due today", "Due tomorrow", "Due in 5 days".
({String text, bool late}) dueLabel(String dueOn, String today) {
  final days = daysBetween(today, dueOn) ?? 0;
  String count(int n) => '$n ${n == 1 ? 'day' : 'days'}';
  if (days < 0) return (text: '${count(-days)} overdue', late: true);
  return (
    text: days == 0
        ? 'Due today'
        : days == 1
        ? 'Due tomorrow'
        : 'Due in ${count(days)}',
    late: false,
  );
}

/// The heading figures: what is owed in all, and what of it is overdue.
({double owed, double overdue, int late}) owingTotals(Owing o) {
  final lateInvoices = o.customers
      .expand((c) => c.invoices)
      .where((i) => i.dueOn.compareTo(o.today) < 0)
      .toList();
  return (
    owed: _round2(o.customers.fold<double>(0, (a, c) => a + c.owed)),
    overdue: _round2(lateInvoices.fold<double>(0, (a, i) => a + i.owed)),
    late: lateInvoices.length,
  );
}

/// By name, receipt number, or any part of the phone however it is written.
List<OwingCustomer> searchOwing(List<OwingCustomer> customers, String term) {
  final t = term.trim().toLowerCase();
  if (t.isEmpty) return customers;
  final digits = RegExp(r'^[\d\s+()-]+$').hasMatch(t)
      ? t.replaceAll(RegExp(r'\D'), '').replaceFirst(RegExp(r'^(260|0)'), '')
      : '';
  return customers
      .where(
        (c) =>
            c.name.toLowerCase().contains(t) ||
            (digits.length >= 3 &&
                c.phone.replaceAll(RegExp(r'\D'), '').contains(digits)) ||
            c.invoices.any((i) => i.saleId.toLowerCase().contains(t)),
      )
      .toList();
}

/// Which sales [amount] settles, oldest first: exactly what the server does.
List<({OwingInvoice invoice, double take})> allocatePayment(
  List<OwingInvoice> invoices,
  double amount,
) {
  var left = _round2(amount);
  return [
    for (final i in invoices)
      () {
        final take = left <= 0 ? 0.0 : (i.owed < left ? i.owed : left);
        left = _round2(left - take);
        return (invoice: i, take: take);
      }(),
  ];
}

/// Whether this payment cannot be taken: nothing paid, or more than owed.
bool settlementInvalid(double amount, double owed) =>
    !(amount > 0) || amount > owed + 0.005;
