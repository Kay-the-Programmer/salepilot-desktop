import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/features/pos/quick_tender.dart';

/// The tender chips are what remove typing from a cash sale, so the amounts
/// they offer have to be right — and, critically, never a hair UNDER the total
/// (the Charge button gates on `cashReceived >= total`).
void main() {
  test('exact total comes first', () {
    expect(quickTenderAmounts(37.50).first, 37.50);
  });

  test('offers the next note up at each denomination', () {
    // 37.50 → exact, 40 (next 5), then 50 — which is simultaneously the next
    // 10, 20 and 50, so it appears once — then 100. Capped at four.
    expect(quickTenderAmounts(37.50), [37.50, 40, 50, 100]);
    // A total that is already round at the low steps skips straight up.
    expect(quickTenderAmounts(250), [250, 260, 300]);
  });

  test('amounts are unique and ascending', () {
    for (final total in [1.0, 7.25, 37.50, 99.99, 250.0, 1234.56]) {
      final amounts = quickTenderAmounts(total);
      expect(amounts.toSet().length, amounts.length, reason: 'duplicates for $total');
      for (var i = 1; i < amounts.length; i++) {
        expect(amounts[i], greaterThan(amounts[i - 1]), reason: 'not ascending for $total');
      }
    }
  });

  test('never suggests less than the total', () {
    for (final total in [0.01, 4.99, 5.0, 33.33, 100.0, 100.01]) {
      for (final amount in quickTenderAmounts(total)) {
        expect(amount, greaterThanOrEqualTo(total), reason: 'short tender for $total');
      }
    }
  });

  test('an already-round total does not repeat itself', () {
    final amounts = quickTenderAmounts(100);
    expect(amounts.first, 100);
    expect(amounts.where((a) => a == 100).length, 1);
  });

  test('caps the row so it never wraps into a wall of buttons', () {
    expect(quickTenderAmounts(1.0).length, lessThanOrEqualTo(4));
    expect(quickTenderAmounts(1.0, max: 2).length, 2);
  });

  test('nothing to tender for a zero or negative total', () {
    expect(quickTenderAmounts(0), isEmpty);
    expect(quickTenderAmounts(-5), isEmpty);
    expect(quickTenderAmounts(double.nan), isEmpty);
  });

  test('cent rounding cannot land under the total', () {
    // 0.1 + 0.2 = 0.30000000000000004 — the exact chip must cover it.
    final total = 0.1 + 0.2;
    expect(quickTenderAmounts(total).first, greaterThanOrEqualTo(total));
  });
}
