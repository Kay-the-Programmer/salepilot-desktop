import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/core/app_prefs.dart';
import 'package:salepilot_desktop/core/bill_escpos.dart';
import 'package:salepilot_desktop/core/escpos.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/models/customer.dart';
import 'package:salepilot_desktop/data/models/open_tab.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';
import 'package:salepilot_desktop/features/dashboard/dashboard_controller.dart';
import 'package:salepilot_desktop/features/pos/cart_controller.dart';

OpenTab _tab({double beers = 4, Object? offer}) => OpenTab.fromJson({
      'id': 'tab-1',
      'label': 'Table 4',
      'status': 'open',
      'openedAt': '2026-12-20T18:00:00.000Z',
      'offerLabel': 'Birthday',
      'offerDiscountPercent': offer,
      'items': [
        {'id': '1', 'productId': 'beer', 'name': 'Beer', 'price': 25, 'quantity': beers},
        {'id': '2', 'productId': 'beer', 'name': 'Beer', 'price': 30, 'quantity': 2},
      ],
    });

CartItem _line(String id, double price, double qty) =>
    CartItem(productId: id, name: id, sku: id, price: price, quantity: qty, stock: 50);

void main() {
  test('saving a recalled bill sends only what is new', () {
    final tab = _tab();
    expect(tab.newIn([(productId: 'beer', quantity: 6)]), isEmpty);
    expect(tab.newIn([(productId: 'beer', quantity: 7), (productId: 'stew', quantity: 1)]), [
      {'productId': 'beer', 'quantity': 1.0},
      {'productId': 'stew', 'quantity': 1.0},
    ]);
    expect(tab.newIn([(productId: 'beer', quantity: 5)]), isNull, reason: 'something was taken out');
  });

  test('a bill another till added to is not the same bill', () {
    expect(mapEquals(_tab().lines, _tab().lines), isTrue);
    expect(mapEquals(_tab().lines, _tab(beers: 5).lines), isFalse);
  });

  test('a held sale keeps its bill', () {
    final c = CartController()..addLine(_line('beer', 25, 4));
    final held = HeldCart.decode(HeldCart.encode(c.state, bill: _tab()));
    expect(held.bill?.id, 'tab-1');
    expect(held.bill?.lines, _tab().lines);
    expect(HeldCart.decode(HeldCart.encode(c.state)).bill, isNull);
  });

  test('one product at two prices is two lines, each its own', () {
    final c = CartController()
      ..addLine(_line('beer', 25, 4))
      ..addLine(_line('beer', 30, 2))
      ..addLine(_line('beer', 30, 1));
    expect(c.state.items.map((i) => i.quantity), [4, 3]);
    c.increment('beer', line: c.state.items[1]);
    expect(c.state.items.map((i) => i.quantity), [4, 4]);
    c.remove('beer', line: c.state.items[1]);
    expect(c.state.items.map((i) => i.price), [25]);
  });

  test('another customer does not get the last one\'s credit or number', () {
    final c = CartController()..addLine(_line('beer', 25, 4));
    c.setCustomer(Customer(id: 'a', name: 'A', phone: '0977000001', storeCredit: 50));
    c.applyStoreCredit();
    c.setCustomer(Customer(id: 'b', name: 'B'));
    expect(c.state.appliedStoreCredit, 0);
    expect(c.state.customerPhone, isNull);
  });

  test('the exact cash is enough after an exchange', () {
    final c = CartController()..addLine(_line('x', 100.10, 1));
    c.applyExchangeCredit(30.05);
    expect(c.state.totals().total, 70.05);
  });

  test('the printed bill shows the reward the till will take off', () {
    String print(Object? offer) => String.fromCharCodes(
          buildBillEscPos(_tab(offer: offer), StoreSettings(), paperWidth: ReceiptPaperWidth.mm80),
        );
    expect(print(10), allOf(contains('Birthday'), contains('16.00')));
    expect(print(null), isNot(contains('Birthday')));
  });

  test('a long word goes onto the next line instead of being cut', () {
    final sign = List.generate(50, (i) => '${i % 10}').join();
    expect(wrapEscPos(sign, 32).join(), sign);
    final row = String.fromCharCodes((EscPosBuilder(32)..columnsRow('SDC ID', sign)).build());
    expect(row.replaceAll('\n', ''), 'SDC ID$sign');
  });

  test('this till\'s own figures take refunds off', () {
    final now = DateTime(2026, 7, 19, 14);
    final stats = computeDashboardStats([
      SaleRow(
        transactionId: 'r',
        timestamp: now.subtract(const Duration(hours: 1)).toIso8601String(),
        payloadJson: jsonEncode({
          'subtotal': 100, 'discount': 0, 'tax': 16, 'originalTotal': 116, 'totalRefunded': 58,
          'cart': [{'productId': 'a', 'name': 'A', 'price': 100, 'quantity': 1, 'costPrice': 40}],
        }),
        total: 116,
        synced: 1,
      ),
    ], const [], DashboardRange.today, nowOverride: now);
    expect(stats.revenue, closeTo(50, 0.01));
    expect(stats.profit, closeTo(30, 0.01));
    expect(stats.taxTotal, closeTo(8, 0.01));
  });
}
