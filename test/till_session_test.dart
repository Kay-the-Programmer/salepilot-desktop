import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/data/models/cash_session.dart';

/// The till rules, mirrored from the web's CashDrawerModal. The same file is
/// run in the phone app (test/till_session_test.dart).
void main() {
  test('kwacha counts by the same notes and coins as the web', () {
    expect(denominationsFor('ZMW'), [100, 50, 20, 10, 5, 2, 1, 0.5]);
    expect(denominationsFor(null), [100, 50, 20, 10, 5, 2, 1, 0.5]);
    expect(denominationsFor('usd').first, 100);
  });

  test('a count by note adds itself up, to the ngwee', () {
    final d = denominationsFor('ZMW');
    expect(noteTotal(d, {100: 4, 50: 7, 0.5: 3}), 751.5);
    expect(noteTotal(d, {}), 0);
  });

  test('the result reads Drawer balanced, Over or Short', () {
    expect(varianceLabel(0).label, 'Drawer balanced');
    expect(varianceLabel(0.004).balanced, isTrue);
    expect(varianceLabel(12).label, 'Over');
    expect(varianceLabel(-3.5).label, 'Short');
  });

  test('an open shift carries no expected figure', () {
    final s = CashSession.fromJson({
      'id': 's1',
      'openedBy': 'Mary',
      'openingFloat': '200.00',
      'status': 'open',
      'expectedCash': null,
      'movements': [
        {'id': 'm1', 'type': 'pay_out', 'amount': 20, 'reason': 'Taxi'},
        {'id': 'm2', 'type': 'no_sale', 'amount': 0, 'reason': ''},
      ],
      'sales': 3,
    });
    expect(s.isOpen, isTrue);
    expect(s.expectedCash, isNull);
    expect(s.openingFloat, 200);
    expect(s.movements.last.isNoSale, isTrue);
  });

  test('Not now is remembered for the day, per shop', () {
    expect(notNowKey('abc'), 'salepilot.till.notNow.abc');
    expect(dayStamp(DateTime(2026, 3, 7)), '2026-03-07');
  });
}
