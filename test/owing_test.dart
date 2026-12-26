import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/data/models/owing.dart';

/// Collect, mirrored from the web's collectModel.ts and settlement.ts. The
/// same file runs in the phone app.
void main() {
  final owing = Owing.fromJson({
    'today': '2026-12-26',
    'remindersOn': false,
    'customers': [
      {
        'customerId': 'c1',
        'name': 'Mary Banda',
        'phone': '+260 977 123456',
        'owed': 150,
        'dueOn': '2026-12-20',
        'invoices': [
          {'saleId': 'SALE-1', 'soldAt': '2026-12-01', 'dueOn': '2026-12-20', 'owed': 100, 'total': 100},
          {'saleId': 'SALE-2', 'soldAt': '2026-12-10', 'dueOn': '2026-12-30', 'owed': 50, 'total': 80},
        ],
      },
      {'customerId': 'c2', 'name': 'John', 'phone': '', 'owed': 20, 'dueOn': '2026-12-26', 'invoices': [
        {'saleId': 'SALE-3', 'soldAt': '2026-12-25', 'dueOn': '2026-12-26', 'owed': 20, 'total': 20},
      ]},
    ],
  });

  test('due words match the web', () {
    expect(dueLabel('2026-12-20', '2026-12-26').text, '6 days overdue');
    expect(dueLabel('2026-12-25', '2026-12-26').text, '1 day overdue');
    expect(dueLabel('2026-12-26', '2026-12-26').text, 'Due today');
    expect(dueLabel('2026-12-27', '2026-12-26').text, 'Due tomorrow');
    expect(dueLabel('2026-12-31', '2026-12-26').text, 'Due in 5 days');
    expect(dueLabel('2026-12-20', '2026-12-26').late, isTrue);
  });

  test('totals: owed in all, and what of it is overdue', () {
    final t = owingTotals(owing);
    expect(t.owed, 170);
    expect(t.overdue, 100);
    expect(t.late, 1);
  });

  test('search by name, any form of the phone, or receipt number', () {
    expect(searchOwing(owing.customers, 'mary').single.customerId, 'c1');
    expect(searchOwing(owing.customers, '0977 123').single.customerId, 'c1');
    expect(searchOwing(owing.customers, 'sale-3').single.customerId, 'c2');
    expect(searchOwing(owing.customers, '').length, 2);
  });

  test('a payment settles the oldest sale first', () {
    final a = allocatePayment(owing.customers.first.invoices, 120);
    expect(a.map((x) => x.take), [100, 20]);
    final full = allocatePayment(owing.customers.first.invoices, 150);
    expect(full.map((x) => x.take), [100, 50]);
    expect(allocatePayment(owing.customers.first.invoices, 30).last.take, 0);
  });

  test('nothing, or more than owed, cannot be received', () {
    expect(settlementInvalid(0, 150), isTrue);
    expect(settlementInvalid(150.01, 150), isTrue);
    expect(settlementInvalid(150, 150), isFalse);
  });
}
