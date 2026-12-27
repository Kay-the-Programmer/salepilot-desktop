import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/core/money.dart';
import 'package:salepilot_desktop/core/tax/refund.dart';

/// Kept the same in the phone app and the Windows till, like the code it tests.
void main() {
  // Worked out by the server's own round2 (s-back/src/utils/money.ts).
  final serverAnswers = <double, double>{
    2.175: 2.17,
    1.005: 1.01,
    2.4749999999999996: 2.47,
    0.285: 0.29,
    10.075: 10.07,
    99.995: 100,
    33.335: 33.34,
    0.30000000000000004: 0.3,
    1234.565: 1234.57,
    1.12: 1.12,
    15.93103448275862: 15.93,
    0: 0,
    -2.175: -2.17,
    -1.005: -1,
    -0.125: -0.12,
    0.125: 0.13,
    0.375: 0.38,
    59999.995: 60000,
  };

  test('an amount rounds to the cent the server books', () {
    serverAnswers.forEach((amount, cents) {
      expect(round2(amount), cents, reason: '$amount');
    });
    expect(round2(double.nan), 0);
    expect(round2(double.infinity), 0);
  });

  test('the share kept is of the goods, credit counted and delivery not', () {
    // K232 of goods: K100 on store credit, K132 paid, and K20 delivery.
    // Half the goods came back.
    expect(
      keptShare(
        charged: 152,
        storeCreditUsed: 100,
        deliveryFee: 20,
        refunded: 116,
      ),
      0.5,
    );
    expect(
      keptShare(charged: 0, storeCreditUsed: 0, deliveryFee: 0, refunded: 5),
      1,
    );
    expect(
      keptShare(charged: 100, storeCreditUsed: 0, deliveryFee: 0, refunded: 100),
      0,
    );
  });

  group('a return on a sale partly paid with store credit', () {
    // Two at K100 plus 16% tax: K232, of which K100 was store credit.
    RefundResult refund({required double returned, required double already}) =>
        refundForSale(
          soldLines: [
            SoldLine(
              productId: 'p',
              price: 100,
              quantity: 2,
              returned: returned,
            ),
          ],
          returnedQuantities: const {'p': 1},
          saleSubtotal: 200,
          saleTotal: 132,
          storeCreditUsed: 100,
          deliveryFee: 0,
          alreadyRefunded: already,
          taxBreakdown: null,
          storeRatePct: 16,
        );

    test('gives the credit back in proportion', () {
      final first = refund(returned: 0, already: 0);
      expect(first.amount, 116);
      expect(first.storeCredit, 50);
      expect(first.handBack, 66);
    });

    test('the second return is worth as much as the first', () {
      // It used to be quoted at K16: what was left of the K132 paid in money.
      final second = refund(returned: 1, already: 116);
      expect(second.amount, 116);
      expect(second.storeCredit, 50);
      expect(second.handBack, 66);
    });
  });
}
