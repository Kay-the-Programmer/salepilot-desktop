import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/models/customer_order.dart';
import 'package:salepilot_desktop/data/models/open_tab.dart';

/// Table orders, pinned to the SERVER's own wire shape.
///
/// The payloads below are copied from what `/qr-ordering` actually returns
/// (see `s-back/src/services/qr-ordering.service.ts` `presentOrder`, and
/// `s-back/tests/qr-ordering.test.mjs`). A rename on the server shows up here
/// as a failing assertion rather than as a till quietly reading zero off an
/// order a customer is waiting for.
void main() {
  group('an order as the server sends it', () {
    final json = <String, dynamic>{
      'id': 'cord-1',
      'storeId': 'store-1',
      'codeId': 'qrc-1',
      'tableLabel': 'Table 4',
      'status': 'pending',
      'note': 'No ice please',
      'items': [
        {
          'id': 'coi-1',
          'productId': 'prod-beer',
          'name': 'Mosi Lager 375ml',
          'sku': 'DRINK-1',
          'price': 25,
          'costPrice': 15,
          'quantity': 4,
          'unitOfMeasure': 'unit',
          'taxClass': 'standard',
          'trackStock': true,
          'note': null,
        },
        {
          'id': 'coi-2',
          'productId': 'prod-stew',
          'name': 'Beef Stew & Nshima',
          'sku': 'FOOD-1',
          'price': 95,
          'costPrice': 40,
          'quantity': 1,
          'unitOfMeasure': null,
          'taxClass': 'standard',
          // Made to order: the kitchen cooks it, so no stock moves.
          'trackStock': false,
          'note': 'well done',
        },
      ],
      'itemCount': 5,
      'menuTotal': 195,
      'offerDiscount': 19.5,
      'taxToAdd': 0,
      'estimatedTotal': 175.5,
      'offerLabel': 'Birthday 10% off',
      'offerDiscountPercent': 10,
      'placedAt': '2026-12-03T18:04:00.000Z',
      'acceptedAt': null,
      'closedAt': null,
      'tabId': null,
      'saleId': null,
      'decidedReason': null,
      'customerId': 'cust-1',
      'customerName': 'Chanda Mwale',
      'customerPhone': '+260977123456',
    };

    test('the table, the member and the state all survive the trip', () {
      final order = CustomerOrder.fromJson(json);
      expect(order.id, 'cord-1');
      expect(order.tableLabel, 'Table 4');
      expect(order.status, 'pending');
      expect(order.isPending, isTrue);
      expect(order.isOnBill, isFalse);
      expect(order.customerId, 'cust-1');
      expect(order.customerName, 'Chanda Mwale');
      expect(order.customerPhone, '+260977123456');
      expect(order.note, 'No ice please');
    });

    test('the money is the server\'s, not recomputed here', () {
      final order = CustomerOrder.fromJson(json);
      expect(order.menuTotal, 195);
      expect(order.offerDiscount, 19.5);
      expect(order.estimatedTotal, 175.5);
      expect(order.offerDiscountPercent, 10);
      expect(order.offerLabel, 'Birthday 10% off');
    });

    test('the lines carry the price the customer was shown', () {
      final order = CustomerOrder.fromJson(json);
      expect(order.items, hasLength(2));
      expect(order.items.first.price, 25);
      expect(order.items.first.quantity, 4);
      expect(order.items.first.lineTotal, 100);
      expect(order.items.first.taxClass, 'standard');
      expect(order.items.first.trackStock, isTrue);
      expect(order.itemCount, 5);
    });

    test('a made-to-order dish is marked as moving no stock', () {
      final order = CustomerOrder.fromJson(json);
      final stew = order.items.last;
      expect(stew.trackStock, isFalse);
      expect(stew.note, 'well done');
      // No unit came back; the till needs something to show regardless.
      expect(stew.unitOfMeasure, isNull);
    });

    test('an order on a bill knows it', () {
      final order = CustomerOrder.fromJson({
        ...json,
        'status': 'accepted',
        'tabId': 'tab-9',
        'acceptedAt': '2026-12-03T18:06:00.000Z',
      });
      expect(order.isAccepted, isTrue);
      expect(order.isOnBill, isTrue);
      expect(order.isPending, isFalse);
    });

    test('a sold order carries the sale that settled it', () {
      final order = CustomerOrder.fromJson({
        ...json,
        'status': 'fulfilled',
        'saleId': 'SALE-123',
      });
      expect(order.status, 'fulfilled');
      expect(order.saleId, 'SALE-123');
    });

    test('a declined order carries the reason the customer reads', () {
      final order = CustomerOrder.fromJson({
        ...json,
        'status': 'rejected',
        'decidedReason': 'Kitchen is closed',
      });
      expect(order.decidedReason, 'Kitchen is closed');
    });

    test('missing fields do not throw: an older server is still readable', () {
      final order = CustomerOrder.fromJson({'id': 'cord-2', 'tableLabel': 'Bar'});
      expect(order.status, 'pending');
      expect(order.items, isEmpty);
      expect(order.menuTotal, 0);
      expect(order.offerDiscountPercent, isNull);
    });

    test('numbers arriving as strings are still numbers', () {
      // Postgres hands DECIMAL columns back as strings through some drivers,
      // and a price read as zero is a drink given away.
      final order = CustomerOrder.fromJson({
        ...json,
        'menuTotal': '195.00',
        'offerDiscount': '19.50',
        'estimatedTotal': '175.50',
        'offerDiscountPercent': '10.00',
      });
      expect(order.menuTotal, 195);
      expect(order.offerDiscount, 19.5);
      expect(order.estimatedTotal, 175.5);
      expect(order.offerDiscountPercent, 10);
    });
  });

  group('a bill fed by table orders', () {
    test('carries the member and the reward through to the till', () {
      final tab = OpenTab.fromJson({
        'id': 'tab-9',
        'label': 'Table 4',
        'status': 'open',
        'openedAt': '2026-12-03T18:06:00.000Z',
        'items': const [],
        'itemCount': 5,
        'subtotal': 195,
        'customerId': 'cust-1',
        'offerLabel': 'Birthday 10% off',
        'offerDiscountPercent': '10.00',
      });
      expect(tab.customerId, 'cust-1');
      expect(tab.offerLabel, 'Birthday 10% off');
      expect(tab.offerDiscountPercent, 10);
    });

    test('an ordinary bill has neither, and says so', () {
      final tab = OpenTab.fromJson({
        'id': 'tab-10',
        'label': 'Table 5',
        'status': 'open',
        'openedAt': '2026-12-03T18:06:00.000Z',
        'items': const [],
        'itemCount': 0,
        'subtotal': 0,
      });
      expect(tab.customerId, isNull);
      expect(tab.offerDiscountPercent, isNull);
    });
  });

  group('codes, offers and members', () {
    test('a code carries the link it encodes', () {
      final code = QrOrderCode.fromJson({
        'id': 'qrc-1',
        'label': 'Table 4',
        'token': 'AbCdEfGhIjKl',
        'active': true,
        'url': 'https://salepilot.space/order/AbCdEfGhIjKl',
        'scanCount': 12,
        'lastScannedAt': '2026-12-03T18:00:00.000Z',
        'createdAt': '2026-12-01T09:00:00.000Z',
      });
      expect(code.label, 'Table 4');
      expect(code.url, endsWith('/order/AbCdEfGhIjKl'));
      expect(code.active, isTrue);
      expect(code.scanCount, 12);
    });

    test('settings default to off, so nothing goes live by accident', () {
      final settings = QrOrderSettings.fromJson(const {});
      expect(settings.enabled, isFalse);
      expect(settings.birthdayDiscountPercent, 10);
      expect(settings.birthdayWindowDays, 7);
    });

    test('a member shows their birthday the way a person writes it', () {
      final member = QrMember.fromJson({
        'id': 'cust-1',
        'name': 'Chanda Mwale',
        'phone': '0977123456',
        'birthMonth': 12,
        'birthDay': 3,
        'marketingOptIn': true,
        'memberSince': '2026-12-01T09:00:00.000Z',
        'points': 19,
        'orders': 2,
      });
      expect(member.birthday, '3 Dec');
      expect(member.points, 19);
      expect(member.orders, 2);
      expect(member.marketingOptIn, isTrue);
    });

    test('a member who gave no birthday shows nothing rather than a guess', () {
      final member = QrMember.fromJson({'id': 'c', 'name': 'Someone'});
      expect(member.birthday, '');
      expect(member.points, 0);
    });

    test('an offer that was taken down reads as inactive', () {
      final offer = StorePromotion.fromJson({
        'id': 'promo-1',
        'title': 'Two-for-one on draught',
        'body': 'Thursdays, 17:00-19:00',
        'active': false,
        'notifiedCount': 24,
      });
      expect(offer.active, isFalse);
      expect(offer.notifiedCount, 24);
    });
  });
}
