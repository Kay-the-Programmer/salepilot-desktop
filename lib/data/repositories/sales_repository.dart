import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/stock/product_checks.dart' show nameKey;
import '../../core/logger.dart';
import '../../core/money.dart';
import '../../core/tax/refund.dart';
import '../api/api_client.dart';
import '../db/app_database.dart';
import '../models/sale.dart';
import 'products_repository.dart';
import 'overrides_repository.dart';

const _uuid = Uuid();

/// Open receivables plus where they came from, so the till can say plainly
/// whether it is showing the live ledger or only what this machine has cached.
/// A page of sales history, and whether the wider store history was reachable.
class SalesHistoryResult {
  const SalesHistoryResult({required this.sales, required this.fromServer});

  final List<Sale> sales;

  /// False when the server could not be reached, so the list is this till's
  /// own sales only. Worth saying out loud rather than showing a short list as
  /// though it were the whole story.
  final bool fromServer;
}

class ReceivablesResult {
  const ReceivablesResult({required this.sales, required this.fromServer});

  final List<Sale> sales;

  /// False when the server was unreachable and these are cached rows — the
  /// list may then be missing invoices raised elsewhere.
  final bool fromServer;
}

class SalesRepository {
  SalesRepository({
    required this.api,
    required this.db,
    required this.products,
  });

  final ApiClient api;
  final AppDatabase db;
  final ProductsRepository products;

  /// Builds a Sale with a client-generated transactionId and current timestamp.
  Sale buildSale({
    required List<CartItem> cart,
    required double subtotal,
    required double tax,
    required double discount,
    required double total,
    required double amountPaid,
    required String paymentStatus,
    String? customerId,
    String? customerName,
    String? customerPhone,
    double storeCreditUsed = 0,
    double? cashReceived,
    double? changeDue,
    String? dueDate,
    List<Payment> payments = const [],
    String? tabLabel,
    String? overrideId,
    String? soldBy,

    /// When it was sold, for a sale typed up from an earlier day.
    String? timestamp,
  }) {
    return Sale(
      transactionId: _uuid.v4(),
      timestamp: timestamp ?? DateTime.now().toUtc().toIso8601String(),
      cart: cart,
      subtotal: subtotal,
      tax: tax,
      discount: discount,
      total: total,
      amountPaid: amountPaid,
      paymentStatus: paymentStatus,
      storeCreditUsed: storeCreditUsed,
      customerId: customerId,
      customerName: customerName,
      customerPhone: customerPhone,
      cashReceived: cashReceived,
      changeDue: changeDue,
      dueDate: dueDate,
      payments: payments,
      tabLabel: tabLabel,
      overrideId: overrideId,
      soldBy: soldBy,
    );
  }

  /// Persists the sale locally + enqueues it for sync, then attempts an
  /// immediate push. The sale is considered "complete" the moment it lands
  /// in local SQLite — sync is best-effort from there.
  Future<Sale> finalizeSale(Sale sale) async {
    // A product added offline may have reached the shop while it sat in this
    // basket, and is known by the server's id since.
    final ids = <String, String>{
      for (final item in sale.cart)
        item.productId: await db.serverProductId(item.productId),
    };
    var payload = jsonEncode(sale.toJson());
    ids.forEach((was, now) {
      if (was != now) payload = payload.replaceAll(was, now);
    });
    // A customer saved offline has an id the shop has never seen, and the sale
    // was refused for it. Without one the shop finds or adds them by phone.
    final sent = jsonDecode(payload) as Map<String, dynamic>;
    if ('${sent['customerId'] ?? ''}'.startsWith('local-')) sent.remove('customerId');

    await db.transaction(() async {
      await db.insertSale(SalesCompanion.insert(
        transactionId: sale.transactionId,
        timestamp: sale.timestamp,
        payloadJson: payload,
        total: sale.total,
        customerName: Value(sale.customerName),
      ));
      await db.enqueueSync(SyncQueueCompanion.insert(
        endpoint: '/sales',
        bodyJson: jsonEncode(sent),
        refKey: Value(sale.transactionId),
        // Sale's transactionId doubles as the idempotency key — a retry after a
        // lost response is deduped by the server instead of double-recording.
        idempotencyKey: Value(sale.transactionId),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ));
    });

    // Local stock decrement (best-effort; server is source of truth on re-pull).
    // Made-to-order lines are skipped: the server will not decrement them when
    // this sale lands, so decrementing here would leave the till disagreeing
    // with the server until the next full pull.
    final decrements = <String, double>{};
    for (final item in sale.cart) {
      if (!item.trackStock) continue;
      decrements.update(ids[item.productId]!, (q) => q + item.quantity, ifAbsent: () => item.quantity);
    }
    await products.decrementLocalStock(decrements);

    return sale;
  }

  /// Maximum transient-failure attempts before an entry is parked in the
  /// dead-letter (so a persistently-failing item can't retry forever).
  static const _maxRetries = 10;

  /// Try to push a single queue entry. Honors the entry's HTTP [method] and
  /// idempotency key. Classifies the outcome so the engine knows whether to
  /// keep going or stop:
  ///   - [PushResult.done]        synced (or server already had it) — removed.
  ///   - [PushResult.deadLettered] permanently rejected / gave up — parked.
  ///   - [PushResult.retryLater]  transient or access-blocked — backed off.
  Future<PushResult> pushQueueEntry(SyncQueueRow entry) async {
    final method = entry.method.toUpperCase();
    final headers = entry.idempotencyKey != null
        ? {'X-Idempotency-Key': entry.idempotencyKey!}
        : null;
    try {
      final body = entry.bodyJson.isEmpty ? null : jsonDecode(entry.bodyJson);
      final dynamic res = switch (method) {
        'PUT' => await api.put(entry.endpoint, body: body, headers: headers),
        'PATCH' => await api.patch(entry.endpoint, body: body, headers: headers),
        'DELETE' => await api.delete(entry.endpoint, body: body, headers: headers),
        _ => await api.post(entry.endpoint, body: body, headers: headers),
      };
      await _adoptServerProductId(entry, res);
      await _markDone(entry);
      return PushResult.done;
    } on ApiException catch (e) {
      final status = e.statusCode;
      // The books are closed for the sale's date. Checked BEFORE the 409 rule:
      // servers before 2026-12-17 answered a closed period with 409, the code
      // that otherwise means "already recorded", so a refused sale was marked
      // synced and silently never reached the books. Parked, visibly: waiting
      // cannot reopen a period, a person has to.
      final bodyCode = e.body is Map ? (e.body as Map)['code'] : null;
      if (status == 423 || bodyCode == 'BOOKS_LOCKED') {
        await db.markDeadLetter(
          entry.id,
          'Books are closed for this date — ask your accountant to reopen '
          'the period, then retry. ${e.message}',
        );
        return PushResult.deadLettered;
      }
      // Too old for a cashier to send. Trying again changes nothing until a
      // manager is signed in, so it waits where it can be seen, with a retry.
      if (bodyCode == 'BACKDATE_NEEDS_MANAGER') {
        await db.markDeadLetter(
          entry.id,
          'More than 14 days old. A manager has to sign in and retry it.',
        );
        return PushResult.deadLettered;
      }
      // 409 = server already has it; 404 on a DELETE = already gone. Both mean
      // server state already matches our intent → done.
      //
      // Not so for a product: there a 409 says the SKU or barcode belongs to
      // another one, and calling that done lost the edit without a word. Only
      // the same product, already there from an attempt whose answer was lost,
      // is done.
      final existing = e.body is Map ? (e.body as Map)['existingProduct'] : null;
      final sent = entry.bodyJson.isEmpty ? null : jsonDecode(entry.bodyJson);
      final sameProduct = method == 'POST' &&
          existing is Map &&
          sent is Map &&
          nameKey('${existing['name']}') == nameKey('${sent['name']}');
      final conflict = status == 409 &&
          entry.endpoint.startsWith('/products') &&
          bodyCode != 'ALREADY_RECORDED';
      if (conflict && !sameProduct) {
        await db.markDeadLetter(entry.id, e.message);
        return PushResult.deadLettered;
      }
      if (status == 409 || (status == 404 && method == 'DELETE')) {
        if (sameProduct) await _adoptServerProductId(entry, existing);
        await _markDone(entry);
        return PushResult.done;
      }
      // A manager's approval is missing, or the one we had has expired or been
      // spent. No amount of retrying produces one, so the sale is parked where
      // it can be SEEN (Diagnostics lists parked entries and offers a retry)
      // rather than left spinning against a server that will refuse it every
      // time. This is the one 403 that must not be treated as environmental:
      // the sale is money that already changed hands, and a silent forever-loop
      // is how a paid sale goes missing from the books entirely.
      if (overrideRequestFrom(e) != null) {
        await db.markDeadLetter(
          entry.id,
          'Needs a manager: ${e.message}',
        );
        return PushResult.deadLettered;
      }
      // Permanent client errors (bad payload) — retrying can never succeed, so
      // park immediately rather than let it wedge the queue. 401/402/403/408/429
      // are environmental (auth / module paywall / subscription / rate limit)
      // and excluded — 402 MODULE_LOCKED clears once the store buys the add-on.
      final permanent = status != null &&
          status >= 400 &&
          status < 500 &&
          status != 401 &&
          status != 402 &&
          status != 403 &&
          status != 408 &&
          status != 429;
      if (permanent && !_isMoneyMovement(entry)) {
        await db.markDeadLetter(entry.id, 'HTTP $status: ${e.message}');
        return PushResult.deadLettered;
      }
      // Access-blocked (401 auth / 402 paywall / 403 subscription / 429 rate
      // limit) retries indefinitely — it'll succeed once access is restored.
      // Genuinely transient errors (5xx / 408) give up after _maxRetries, except
      // for money movements (see [_isMoneyMovement]), which are only parked when
      // the server has flatly refused them that many times.
      final blocked = status == 401 || status == 402 || status == 403 || status == 429;
      return _backoff(entry, 'HTTP ${status ?? '-'}: ${e.message}',
          allowDeadLetter: !blocked && (permanent || !_isMoneyMovement(entry)));
    } catch (e) {
      // No HTTP status at all — the network or the host was unreachable. That is
      // the normal offline case, so it must never consume the retry budget:
      // parking a queued write here is how offline work gets silently lost.
      return _backoff(entry, e.toString(), allowDeadLetter: false);
    }
  }

  /// Records of money that already changed hands: the customer has paid and
  /// walked away, and nothing on the device can re-create the transaction.
  /// These outlast any outage or server fault; only a write the server keeps
  /// refusing is set aside, visibly, with a retry — the server dedupes replays
  /// by `X-Idempotency-Key`, and answers 409 for a transactionId it already
  /// has, so an endless retry can never double-record a sale.
  static bool _isMoneyMovement(SyncQueueRow entry) =>
      entry.endpoint.startsWith('/sales') ||
      entry.endpoint.startsWith('/returns') ||
      // A recorded expense is cash that already left the drawer; the cashier
      // can't reconstruct it later either.
      entry.endpoint.startsWith('/expenses');

  /// Rebuilds the sync queue from the local sale ledger and un-parks money
  /// movements stranded by an earlier build. Runs at startup so a sale can
  /// survive a lost queue entry, a crash mid-drain, or a bad park decision —
  /// the sale row in SQLite is the source of truth, not the queue.
  Future<int> recoverUnsyncedSales() async {
    var recovered = 0;
    try {
      recovered += await db.reviveParkedEntries('/sales');
      recovered += await db.reviveParkedEntries('/returns');
      recovered += await db.reviveParkedEntries('/expenses');

      for (final sale in await db.unsyncedSales()) {
        if (await db.anyEntryForRefKey(sale.transactionId) != null) continue;
        await db.enqueueSync(SyncQueueCompanion.insert(
          endpoint: '/sales',
          bodyJson: sale.payloadJson,
          refKey: Value(sale.transactionId),
          idempotencyKey: Value(sale.transactionId),
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ));
        recovered++;
      }
    } catch (e, st) {
      log.e('Unsynced-sale recovery failed', error: e, stackTrace: st);
    }
    return recovered;
  }

  /// A product created offline carries a provisional `local-*` id. When its
  /// queued create finally lands, swap in the id the server assigned so the
  /// stock adjustments and edits queued behind it address a real product
  /// instead of 404ing (they were silently lost before).
  Future<void> _adoptServerProductId(SyncQueueRow entry, dynamic res) async {
    final refKey = entry.refKey;
    if (refKey == null || !refKey.startsWith('product:')) return;
    final localId = refKey.substring('product:'.length);
    final json = res is Map
        ? Map<String, dynamic>.from(res)
        : (res is List && res.isNotEmpty && res.first is Map)
            ? Map<String, dynamic>.from(res.first as Map)
            : const <String, dynamic>{};
    final serverId = json['id'] ?? (json['product'] is Map ? (json['product'] as Map)['id'] : null);
    if (serverId is! String || serverId.isEmpty) return;
    await db.remapProductId(localId, serverId);
  }

  Future<void> _markDone(SyncQueueRow entry) async {
    final refKey = entry.refKey;
    if (refKey != null && refKey.startsWith('expense:')) {
      await db.markExpenseSynced(refKey.substring('expense:'.length));
    } else if (refKey != null && !refKey.startsWith('product:')) {
      await db.markSaleSynced(refKey);
    }
    await db.deleteSyncEntry(entry.id);
  }

  /// Sales still owing money — what the "Record payment" flow lists.
  ///
  /// Read from the local cache, so a till that is offline can still take money
  /// against an invoice it already knows about.
  Future<List<Sale>> unpaidSales({int limit = 200}) async {
    final rows = await db.recentSales(limit: limit);
    final list = <Sale>[];
    for (final r in rows) {
      try {
        final json = jsonDecode(r.payloadJson) as Map<String, dynamic>;
        final sale = saleFromCache(json);
        if (sale.balanceDue > 0) list.add(sale);
      } catch (_) {/* skip malformed */}
    }
    return list;
  }

  /// The sales history this till can show, newest first.
  ///
  /// The local cache is what gets displayed, always. The server pull is an
  /// enrichment: it folds in sales rung up on the web app or another till, so
  /// "find that receipt" works for a customer who was served at a different
  /// counter. Everything fetched is cached first, which means one code path
  /// renders the list whether or not the network answered, and a till mid
  /// outage still shows its own sales rather than an error.
  ///
  /// [fromServer] on the result says whether the wider history was reachable,
  /// so the screen can say "showing this till only" instead of quietly
  /// pretending the list is complete.
  Future<SalesHistoryResult> history({int limit = 200}) async {
    var fromServer = false;
    try {
      final res = await api.get('/sales', query: {'page': 1, 'limit': limit});
      for (final row in _saleRows(res)) {
        final sale = saleFromJson(row);
        if (sale.transactionId.isEmpty) continue;
        // A sale still draining out of this till's sync queue holds the truth
        // about payments the server has not seen yet; overwriting it with the
        // server's older copy would make a settled invoice look unpaid.
        final cached = await _cachedSale(sale.transactionId);
        if (_paidAhead(cached, sale)) continue;
        await db.cacheServerSale(SalesCompanion.insert(
          transactionId: sale.transactionId,
          timestamp: sale.timestamp,
          payloadJson: jsonEncode(sale.toJson()),
          total: sale.total,
          customerName: Value(sale.customerName),
          synced: const Value(1),
        ));
      }
      fromServer = true;
    } catch (e, st) {
      log.w('Sales history fetch failed; showing this till only', error: e, stackTrace: st);
    }

    final rows = await db.recentSales(limit: limit);
    final sales = <Sale>[];
    for (final r in rows) {
      try {
        sales.add(saleFromCache(jsonDecode(r.payloadJson) as Map<String, dynamic>));
      } catch (_) {/* skip malformed */}
    }
    return SalesHistoryResult(
      sales: await _withCustomerNames(sales),
      fromServer: fromServer,
    );
  }

  /// The store's OPEN RECEIVABLES — every sale still owing money, from the
  /// server.
  ///
  /// "Record payment" settles receivables, so it has to list the receivables
  /// ledger, not whatever happens to be cached on this machine. The local cache
  /// holds the newest 200 sales made ON THIS TILL: an invoice raised last
  /// quarter, or one rung up on the web app or another till, was simply absent
  /// from the list, and the cashier had no way to take the money for it.
  ///
  /// Asked for by payment status so the server does the filtering; unpaid and
  /// partially-paid are separate values there, hence two calls. Anything
  /// fetched is cached, which also means [recordPayment]'s local update has a
  /// row to write against.
  ///
  /// Falls back to the cache when the server can't be reached — a till mid
  /// outage keeps working against what it knows, which is the old behaviour.
  Future<ReceivablesResult> openReceivables({int limit = 200}) async {
    try {
      final byId = <String, Sale>{};
      for (final status in const ['unpaid', 'partially_paid']) {
        // The endpoint always orders newest-first; a receivables list wants the
        // longest-overdue debt at the top, so the sort is applied below.
        final res = await api.get('/sales', query: {
          'paymentStatus': status,
          'page': 1,
          'limit': limit,
        });
        for (final row in _saleRows(res)) {
          final sale = saleFromJson(row);
          if (sale.transactionId.isEmpty) continue;
          if (sale.balanceDue <= 0) continue;
          byId[sale.transactionId] = sale;
        }
      }

      // Reconcile against the cache. A local copy that shows MORE paid than the
      // server does is holding a payment that hasn't drained from the queue
      // yet; the server's copy would erase it, and the cashier — seeing the
      // invoice as untouched — could take the same money a second time. The
      // local figure stands until the queued payment lands, at which point the
      // server catches up and its copy wins normally.
      final reconciled = <Sale>[];
      for (final server in byId.values) {
        final cached = await _cachedSale(server.transactionId);
        final localIsAhead = _paidAhead(cached, server);
        final sale = localIsAhead ? cached! : server;
        if (sale.balanceDue <= 0) continue; // settled locally already
        reconciled.add(sale);
        if (localIsAhead) continue;
        await db.cacheServerSale(SalesCompanion.insert(
          transactionId: sale.transactionId,
          timestamp: sale.timestamp,
          payloadJson: jsonEncode(sale.toJson()),
          total: sale.total,
          customerName: Value(sale.customerName),
          // Came FROM the server, so it is by definition already synced.
          synced: const Value(1),
        ));
      }

      reconciled.sort(_byDue);
      return ReceivablesResult(sales: await _withCustomerNames(reconciled), fromServer: true);
    } catch (e, st) {
      log.w('Receivables fetch failed; falling back to the local cache', error: e, stackTrace: st);
      final cached = await unpaidSales(limit: limit);
      cached.sort(_byDue);
      return ReceivablesResult(sales: await _withCustomerNames(cached), fromServer: false);
    }
  }

  /// Fill in the customer name from the local customers cache wherever the
  /// sale itself doesn't carry one.
  ///
  /// A sale rung up at the till stores only `customerId` server-side — the
  /// `customerDetails` snapshot is written by the online shop, not the POS — so
  /// an invoice charged to an account came back from `GET /sales` with no name
  /// and every row on the receivables list read "Walk-in". The server now
  /// resolves the name itself, but this till may be talking to an older
  /// backend, and the id is enough to answer the question locally.
  Future<List<Sale>> _withCustomerNames(List<Sale> sales) async {
    final needing = sales
        .where((s) => (s.customerName ?? '').trim().isEmpty && (s.customerId ?? '').isNotEmpty)
        .toList();
    if (needing.isEmpty) return sales;

    final names = {
      for (final c in await db.allCustomers()) c.id: c.name,
    };
    if (names.isEmpty) return sales;

    return [
      for (final s in sales)
        if ((s.customerName ?? '').trim().isEmpty && names[s.customerId] != null)
          s.copyWith(customerName: names[s.customerId])
        else
          s,
    ];
  }

  /// Whoever should have paid first on top. A sale with no due date counts as
  /// due 30 days after it, the same as on the server.
  static int _byDue(Sale a, Sale b) {
    String key(Sale s) {
      final due = s.dueDate;
      if (due != null && due.length >= 10) return due.substring(0, 10);
      final sold = DateTime.tryParse(s.timestamp)?.add(const Duration(days: 30));
      return sold?.toIso8601String().substring(0, 10) ?? '9999';
    }

    final byDay = key(a).compareTo(key(b));
    return byDay != 0 ? byDay : a.timestamp.compareTo(b.timestamp);
  }

  /// This till's copy of a sale, if it has one.
  Future<Sale?> _cachedSale(String transactionId) async {
    final row = await db.saleById(transactionId);
    if (row == null) return null;
    try {
      return saleFromCache(jsonDecode(row.payloadJson) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Whether this till knows of a payment the server does not have yet.
  static bool _paidAhead(Sale? cached, Sale server) =>
      cached != null && cached.paidBeforeRefunds > server.paidBeforeRefunds + 0.005;

  /// `GET /sales` answers with a bare list, or `{items: [...]}` when paginated.
  List<Map<String, dynamic>> _saleRows(dynamic res) {
    final raw = res is Map && res['items'] is List
        ? res['items'] as List
        : res is List
            ? res
            : const [];
    return [
      for (final e in raw)
        if (e is Map) Map<String, dynamic>.from(e),
    ];
  }

  /// Take money against an invoice at the till.
  ///
  /// Updates the cached sale immediately (so the list and any receipt reprint
  /// reflect it at once) and queues the server call, which is what actually
  /// reduces the customer's account balance. Queued rather than sent directly
  /// so a payment taken during an outage isn't lost.
  Future<Sale> recordPayment({
    required Sale sale,
    required double amount,
    required String method,
    String? reference,
  }) async {
    if (amount <= 0) {
      throw ArgumentError('A payment must be greater than zero.');
    }
    final outstanding = sale.balanceDue;
    if (amount - outstanding > 0.005) {
      throw ArgumentError('That is more than the ${outstanding.toStringAsFixed(2)} still owing.');
    }

    final paymentId = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();
    final paid = sale.copyWith(amountPaid: round2(sale.amountPaid + amount));
    final updated = paid.copyWith(
      paymentStatus: paid.balanceDue <= 0 ? 'paid' : 'partially_paid',
      payments: [
        ...sale.payments,
        Payment(id: paymentId, date: now, amount: amount, method: method, reference: reference),
      ],
    );

    await db.transaction(() async {
      await db.customUpdate(
        'UPDATE sales SET payload_json = ? WHERE transaction_id = ?',
        variables: [
          Variable.withString(jsonEncode(updated.toJson())),
          Variable.withString(sale.transactionId),
        ],
        updates: {db.sales},
      );
      await db.enqueueSync(SyncQueueCompanion.insert(
        endpoint: '/sales/${sale.transactionId}/payments',
        bodyJson: jsonEncode({
          'amount': amount,
          'method': method,
          'date': now,
          'reference': ?reference,
        }),
        refKey: Value('payment-$paymentId'),
        // The server dedupes on this, so a retry after a lost response can't
        // take the customer's money twice.
        idempotencyKey: Value(paymentId),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ));
    });

    return updated;
  }

  /// Tell the server how much of an exchange refund the replacement goods
  /// covered, so cash actually paid out stays derivable from the record.
  ///
  /// Queued rather than sent directly: it is bookkeeping detail, and it must not
  /// be able to fail the sale that just completed.
  Future<void> reportExchangeCreditApplied({
    required String returnId,
    required double applied,
  }) async {
    await db.enqueueSync(SyncQueueCompanion.insert(
      endpoint: '/returns/$returnId/exchange-credit',
      method: const Value('PATCH'),
      bodyJson: jsonEncode({'exchangeCreditApplied': applied}),
      refKey: Value('exchange-credit-$returnId'),
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  static String? _nonEmpty(dynamic v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  /// The customer snapshot stored on the sale. Arrives as a map from the API,
  /// but a cached row may hold it as an encoded string.
  static String? _customerDetailsName(dynamic details) {
    if (details is Map) return _nonEmpty(details['name']);
    if (details is String && details.isNotEmpty) {
      try {
        final decoded = jsonDecode(details);
        if (decoded is Map) return _nonEmpty(decoded['name']);
      } catch (_) {/* not JSON */}
    }
    return null;
  }

  static double _toDouble(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  /// A sale saved on this till.
  ///
  /// One saved by an earlier version after a return kept its full total and
  /// payment, where the server takes the refund off both. Read as it stood, it
  /// always looked further ahead than the server's copy and was never replaced.
  static Sale saleFromCache(Map<String, dynamic> j) {
    final refunded = _toDouble(j['totalRefunded']);
    if (refunded <= 0 || j.containsKey('returnedOnAccount')) return saleFromJson(j);
    return saleFromJson({
      ...j,
      'originalTotal': j['originalTotal'] ?? j['total'],
      'total': _toDouble(j['total']) - refunded,
      'amountPaid': _toDouble(j['amountPaid']) - refunded,
    });
  }

  /// A sale as the server sends it.
  static Sale saleFromJson(Map<String, dynamic> j) {
    final cartRaw = (j['cart'] as List?) ?? const [];
    final paymentsRaw = (j['payments'] as List?) ?? const [];
    return Sale(
      transactionId: (j['transactionId'] ?? '').toString(),
      timestamp: (j['timestamp'] ?? '').toString(),
      cart: cartRaw.map((e) => CartItem.fromJson(Map<String, dynamic>.from(e as Map))).toList(),
      subtotal: _toDouble(j['subtotal']),
      tax: _toDouble(j['tax']),
      discount: _toDouble(j['discount']),
      total: _toDouble(j['total']),
      amountPaid: _toDouble(j['amountPaid']),
      paymentStatus: (j['paymentStatus'] ?? 'paid').toString(),
      storeCreditUsed: _toDouble(j['storeCreditUsed']),
      customerId: j['customerId']?.toString(),
      // `GET /sales` has no `customerName` column — the name it knows lives in
      // the `customerDetails` snapshot taken at the time of sale. Reading only
      // `customerName` meant every invoice fetched from the server showed as
      // "Walk-in", which is exactly the wrong thing on a receivables list.
      // Sales built locally DO carry `customerName`, so it still wins when set.
      customerName: _nonEmpty(j['customerName']) ?? _customerDetailsName(j['customerDetails']),
      customerPhone: _nonEmpty(j['customerPhone']),
      cashReceived: j['cashReceived'] == null ? null : _toDouble(j['cashReceived']),
      changeDue: j['changeDue'] == null ? null : _toDouble(j['changeDue']),
      dueDate: j['dueDate']?.toString(),
      payments: paymentsRaw
          .map((e) => Payment.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      channel: (j['channel'] ?? 'pos').toString(),
      attendedBy: _nonEmpty(j['attendedBy']),
      deliveryFee: _toDouble(j['deliveryFee']),
      // Written by the local return flow, and sent by the server as
      // `totalRefunded` on a sale that has had goods back.
      totalRefunded: _toDouble(j['totalRefunded']),
      returnedOnAccount: _toDouble(j['returnedOnAccount']),
      // The charged total, which `total` is NOT once a refund exists: the
      // sales endpoint nets refunds out of `total` and sends the charged
      // figure under this name. See Sale.originalTotal.
      originalTotal: j['originalTotal'] == null
          ? null
          : _toDouble(j['originalTotal']),
      taxBreakdown: taxBreakdownFrom(j['taxBreakdown']),
    );
  }

  /// The sale's stored tax split, which carries the rate it was CHARGED at.
  /// Absent on a sale raised before the field existed, and the refund rule
  /// falls back to the store's current rate — which is what the server does
  /// with the same row.
  static List<SaleTaxRow>? taxBreakdownFrom(Object? raw) {
    if (raw is! List || raw.isEmpty) return null;
    final rows = <SaleTaxRow>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      rows.add(SaleTaxRow(
        taxClass: '${entry['taxClass'] ?? entry['tax_class'] ?? 'standard'}',
        ratePct: _toDouble(entry['ratePct'] ?? entry['rate_pct']),
        // Needed by the receipt, which prints the split per class. Absent on a
        // sale raised before the breakdown was stored, and 0 then.
        net: _toDouble(entry['net']),
        tax: _toDouble(entry['tax']),
      ));
    }
    return rows.isEmpty ? null : rows;
  }

  Future<PushResult> _backoff(
    SyncQueueRow entry,
    String error, {
    required bool allowDeadLetter,
  }) async {
    if (allowDeadLetter && entry.retries + 1 >= _maxRetries) {
      await db.markDeadLetter(
        entry.id,
        'Gave up after ${entry.retries + 1} attempts: $error',
      );
      return PushResult.deadLettered;
    }
    await db.updateSyncFailure(entry.id, error, _nextAttempt(entry.retries + 1));
    return PushResult.retryLater;
  }

  static int _nextAttempt(int retries) {
    // Exponential backoff capped at 5 minutes.
    final seconds = (1 << retries).clamp(2, 300);
    return DateTime.now().millisecondsSinceEpoch + seconds * 1000;
  }
}

/// Outcome of attempting to push a single sync-queue entry.
enum PushResult { done, retryLater, deadLettered }
