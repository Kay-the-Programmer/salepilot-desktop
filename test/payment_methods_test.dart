import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/models/store_settings.dart';

/// What a sale records as its tender has to be one of the store's OWN payment
/// methods — the same list Settings shows — or the figures can't be reported on
/// and the cash box appears for the wrong things.
void main() {
  StoreSettings withMethods(List<PaymentMethod> methods) =>
      StoreSettings(paymentMethods: methods);

  group('the store list wins', () {
    test('configured methods are used verbatim', () {
      final s = withMethods(const [
        PaymentMethod(id: 'cash', name: 'CASH'),
        PaymentMethod(id: 'zamtel', name: 'Zamtel Kwacha'),
      ]);
      expect(s.effectiveMethods.map((m) => m.name), ['CASH', 'Zamtel Kwacha']);
    });

    test('a store with none configured falls back to what the server seeds', () {
      // Must match s-back settings.controller's defaults, or the till offers
      // tenders the store's own Settings page has never heard of.
      expect(StoreSettings().effectiveMethods.map((m) => m.id), ['cash', 'airtel', 'mtn']);
      expect(StoreSettings().effectiveMethods.map((m) => m.name), ['CASH', 'AIRTEL', 'MTN']);
    });

    test('a method not in the list is not recognised', () {
      final s = withMethods(const [PaymentMethod(id: 'cash', name: 'CASH')]);
      expect(s.methodByName('Bitcoin'), isNull);
      expect(s.methodByName('CASH')?.id, 'cash');
      // Matching ignores case — the chips render whatever Settings holds.
      expect(s.methodByName('cash')?.id, 'cash');
    });
  });

  group('knowing which tender takes physical cash', () {
    test('by id, so a renamed cash method still asks for the amount', () {
      final s = withMethods(const [PaymentMethod(id: 'cash', name: 'Ndalama')]);
      expect(s.isCashMethod('Ndalama'), isTrue,
          reason: 'renaming CASH must not remove the cash box and change due');
    });

    test('by name for older settings rows carrying no useful id', () {
      final s = withMethods(const [PaymentMethod(id: 'method-3', name: 'Cash on hand')]);
      expect(s.isCashMethod('Cash on hand'), isTrue);
    });

    test('mobile money is not cash', () {
      final s = withMethods(const [
        PaymentMethod(id: 'cash', name: 'CASH'),
        PaymentMethod(id: 'airtel', name: 'AIRTEL'),
      ]);
      expect(s.isCashMethod('AIRTEL'), isFalse);
      expect(s.isCashMethod(null), isFalse);
      expect(s.isCashMethod(''), isFalse);
    });

    test('"Mobile Cash" is mobile money, as the server books it', () {
      final s = withMethods(const [PaymentMethod(id: 'm1', name: 'Mobile Cash'), PaymentMethod(id: 'm2', name: 'Zamtel')]);
      expect(s.isCashMethod('Mobile Cash'), isFalse);
      expect(s.isMobileMoneyMethod('Mobile Cash'), isTrue);
      expect(s.isMobileMoneyMethod('Zamtel'), isTrue);
      expect(s.isMobileMoneyMethod('Card'), isFalse);
      expect(s.isMobileMoneyMethod(null), isFalse);
    });

    test('an unknown tender is not treated as cash', () {
      final s = withMethods(const [PaymentMethod(id: 'airtel', name: 'AIRTEL')]);
      expect(s.isCashMethod('Card'), isFalse);
    });
  });

  test('methods survive a settings round-trip', () {
    final s = StoreSettings.fromJson({
      'storeName': 'Corner Bar',
      'paymentMethods': [
        {'id': 'cash', 'name': 'CASH'},
        {'id': 'mtn', 'name': 'MTN'},
      ],
    });
    expect(s.effectiveMethods.length, 2);
    expect(s.isCashMethod('CASH'), isTrue);
    expect(s.isCashMethod('MTN'), isFalse);
  });
}
