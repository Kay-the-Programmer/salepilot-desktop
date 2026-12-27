import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/money.dart';
import '../../core/tax/refund.dart';
import '../api/api_client.dart';
import '../db/app_database.dart';
import '../models/return_record.dart';
import '../models/sale.dart';
import 'products_repository.dart';
import 'sales_repository.dart';

const _uuid = Uuid();

class ReturnsRepository {
  ReturnsRepository({required this.api, required this.db, required this.products});

  final ApiClient api;
  final AppDatabase db;
  final ProductsRepository products;

  /// Returns the most recent sales held in the local cache.
  Future<List<Sale>> recentSales({int limit = 50}) async {
    final rows = await db.recentSales(limit: limit);
    final list = <Sale>[];
    for (final r in rows) {
      try {
        list.add(SalesRepository.saleFromCache(jsonDecode(r.payloadJson) as Map<String, dynamic>));
      } catch (_) {/* skip malformed */}
    }
    return list;
  }

  /// Persist + enqueue a return. Updates local stock for restocked items,
  /// annotates the original sale's payload with refund metadata, and queues
  /// a `POST /returns` request for the sync engine to drain.
  Future<ReturnRecord> createReturn({
    required Sale originalSale,
    required List<ReturnLineItem> items,
    required RefundResult refund,
    required String refundMethod,
    DateTime? when,
    String? overrideId,
  }) async {
    final ts = (when ?? DateTime.now()).toUtc().toIso8601String();
    final record = ReturnRecord(
      id: _uuid.v4(),
      originalSaleId: originalSale.transactionId,
      timestamp: ts,
      returnedItems: items,
      // The quoted figures, which are the server's. They used to be added up
      // again here from shelf prices, so a discount was refunded too, and tax
      // twice in a shop whose prices include it.
      subtotalAmount: refund.net,
      taxAmount: refund.tax,
      refundAmount: refund.amount,
      refundMethod: refundMethod,
      overrideId: overrideId,
    );

    await db.transaction(() async {
      // 1) Mark the original sale as returned (full/partial) in the local cache.
      final newPayload = _annotateSaleWithReturn(originalSale, record, refund);
      await db.customUpdate(
        'UPDATE sales SET payload_json = ? WHERE transaction_id = ?',
        variables: [
          Variable.withString(newPayload),
          Variable.withString(originalSale.transactionId),
        ],
        updates: {db.sales},
      );
      // 2) Queue the server POST.
      await db.enqueueSync(SyncQueueCompanion.insert(
        endpoint: '/returns',
        bodyJson: jsonEncode(record.toJson()),
        refKey: Value('return-${record.id}'),
        idempotencyKey: Value(record.id),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ));
    });

    // 3) Restock locally for items the cashier marked as addToStock.
    final restocks = <String, double>{};
    for (final item in items.where((i) => i.addToStock)) {
      restocks.update(item.productId, (q) => q + item.quantity, ifAbsent: () => item.quantity);
    }
    await products.incrementLocalStock(restocks);

    return record;
  }

  /// The sale as the server will send it back: the refund off both the total
  /// and what was paid, and what came off the customer's account beside them.
  String _annotateSaleWithReturn(Sale sale, ReturnRecord r, RefundResult refund) {
    final json = sale.toJson();
    final newRefund = round2(sale.totalRefunded + r.refundAmount);
    json['totalRefunded'] = newRefund;
    json['total'] = round2(sale.chargedTotal - newRefund);
    json['amountPaid'] = round2(sale.amountPaid - r.refundAmount);
    json['returnedOnAccount'] = round2(sale.returnedOnAccount +
        (r.refundMethod == 'on_account' ? refund.handBack : 0));
    // What has gone back, line by line. Only the money was kept, so until the
    // shop answered the same goods could be refunded a second time.
    final back = <String, double>{};
    for (final i in r.returnedItems) {
      back.update(i.productId, (q) => q + i.quantity, ifAbsent: () => i.quantity);
    }
    json['cart'] = [
      for (final item in sale.cart)
        {
          ...item.toJson(),
          'returnedQuantity': item.returnedQuantity + (back.remove(item.productId) ?? 0),
        },
    ];
    json['originalTotal'] ??= sale.chargedTotal;
    json['refundStatus'] = newRefund >= sale.chargedTotal + sale.storeCreditUsed - 0.01
        ? 'fully_refunded'
        : 'partially_refunded';
    return jsonEncode(json);
  }
}
