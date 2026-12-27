import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/repositories/sales_repository.dart';

Map<String, dynamic> row(Map<String, dynamic> more) => {
      'transactionId': 'S-1',
      'timestamp': '2026-12-20T10:00:00.000Z',
      'cart': const [],
      'subtotal': 200,
      'tax': 32,
      'discount': 0,
      'total': 232,
      'amountPaid': 0,
      'paymentStatus': 'unpaid',
      ...more,
    };

void main() {
  test('goods returned on account are no longer owed for', () {
    // K232 on credit, K116 of it brought back: the server takes the refund off
    // the total and off what was paid.
    final sale = SalesRepository.saleFromJson(row({
      'total': 116,
      'originalTotal': 232,
      'totalRefunded': 116,
      'amountPaid': -116,
      'returnedOnAccount': 116,
    }));
    expect(sale.balanceDue, 116);
    expect(sale.paidBeforeRefunds, 0);
  });

  test('money given back leaves the rest still owed', () {
    final sale = SalesRepository.saleFromJson(row({
      'total': 132,
      'originalTotal': 232,
      'totalRefunded': 100,
      'amountPaid': 0,
    }));
    expect(sale.balanceDue, 132);
    expect(sale.paidBeforeRefunds, 100);
  });

  test('a rounding cent does not keep a sale open', () {
    expect(SalesRepository.saleFromJson(row({'amountPaid': 231.999})).balanceDue, 0);
    expect(SalesRepository.saleFromJson(row({'amountPaid': 300})).balanceDue, 0);
  });

  test('a copy saved by an earlier version is read as the server sends it', () {
    // It kept the full total and payment beside the refund.
    final old = SalesRepository.saleFromCache(row({
      'amountPaid': 232,
      'totalRefunded': 116,
    }));
    expect(old.total, 116);
    expect(old.amountPaid, 116);
    expect(old.chargedTotal, 232);
    expect(old.paidBeforeRefunds, 232);
    // Saved again, it is not taken off a second time.
    final again = SalesRepository.saleFromCache(old.toJson());
    expect(again.total, 116);
    expect(again.amountPaid, 116);
  });

  test('a payment keeps everything else the sale carries', () {
    final sale = SalesRepository.saleFromJson(row({
      'total': 136,
      'originalTotal': 252,
      'totalRefunded': 116,
      'deliveryFee': 20,
      'attendedBy': 'Mary',
    }));
    final Sale paid = sale.copyWith(amountPaid: 136, paymentStatus: 'paid');
    expect(paid.originalTotal, 252);
    expect(paid.totalRefunded, 116);
    expect(paid.deliveryFee, 20);
    expect(paid.attendedBy, 'Mary');
    expect(paid.balanceDue, 0);
  });
}
