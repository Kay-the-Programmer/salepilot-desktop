import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/core/tax/refund.dart';
import 'package:salepilot_desktop/data/models/return_record.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/repositories/overrides_repository.dart';
import 'package:salepilot_desktop/data/repositories/products_repository.dart';
import 'package:salepilot_desktop/data/repositories/sales_repository.dart';

/// Manager approvals at the till.
///
/// The bug these defend against: the server refuses an over-limit discount with
/// `403 {requiresOverride}`, the till classified every 403 as environmental,
/// and a sale is a money movement that is retried forever rather than parked.
/// So a cashier who gave 40% off saw the sale complete, printed a receipt and
/// took the cash, while the sale retried against a server that would refuse it
/// every time — for good. Nothing on screen said so.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() async => db.close());

  Future<Sale> ringUpDiscountedSale(SalesRepository repo) {
    return repo.finalizeSale(
      repo.buildSale(
        cart: [
          CartItem(
            productId: 'p1',
            name: 'Cola',
            sku: 'COLA',
            price: 100,
            quantity: 1,
            stock: 10,
          ),
        ],
        subtotal: 100,
        tax: 0,
        discount: 40,
        total: 60,
        amountPaid: 60,
        paymentStatus: 'paid',
      ),
    );
  }

  group('reading the refusal', () {
    test('recognises what the server is asking for', () {
      final req = overrideRequestFrom(
        ApiException(
          403,
          'A manager must approve a discount this large.',
          body: {
            'message': 'A manager must approve a discount this large.',
            'requiresOverride': 'discount',
            'amount': 40,
          },
        ),
      );
      expect(req, isNotNull);
      expect(req!.action, OverrideAction.discount);
      expect(req.amount, 40);
    });

    test('reads every action the server can ask about', () {
      for (final (wire, action) in [
        ('discount', OverrideAction.discount),
        ('refund', OverrideAction.refund),
        ('pay_out', OverrideAction.payOut),
        ('no_sale', OverrideAction.noSale),
      ]) {
        final req = overrideRequestFrom(
          ApiException(403, 'no', body: {'requiresOverride': wire}),
        );
        expect(req?.action, action, reason: wire);
      }
    });

    test('is not confused by the other 403s a till sees', () {
      // A suspended store and a role that lacks a permission both answer 403.
      // Treating either as "fetch a manager" would park a sale that a manager
      // cannot do anything about.
      expect(
        overrideRequestFrom(
          ApiException(403, 'Store suspended', body: {'code': 'STORE_INACTIVE'}),
        ),
        isNull,
      );
      expect(
        overrideRequestFrom(ApiException(403, 'Forbidden', body: null)),
        isNull,
      );
      expect(
        overrideRequestFrom(
          ApiException(402, 'Pay up', body: {'requiresOverride': 'discount'}),
        ),
        isNull,
      );
      expect(overrideRequestFrom(Exception('boom')), isNull);
    });
  });

  group('what the store asks a manager about', () {
    test('gates at the limit, not past it', () {
      // "At or above", because that is what the server does. These three used
      // to assert the opposite, and a till that waved the exact-limit
      // discount through handed the cashier a sale the server then refused -
      // completed at the counter, dead on the next sync, which is precisely
      // what asking beforehand is for.
      const t = OverrideThresholds(discountPercent: 20);
      expect(t.requires(OverrideAction.discount, 19.99), isFalse);
      expect(t.requires(OverrideAction.discount, 20), isTrue);
      expect(t.requires(OverrideAction.discount, 20.01), isTrue);
      expect(t.requires(OverrideAction.discount, 90), isTrue);
    });

    test('a limit of zero does not gate a sale with no discount on it', () {
      // A shop meaning "every discount needs a manager" types 0. Under a
      // plain "at or above" that gated 0% as well, which is nearly every sale
      // in the shop.
      const t = OverrideThresholds(discountPercent: 0);
      expect(t.requires(OverrideAction.discount, 0), isFalse);
      expect(t.requires(OverrideAction.discount, 0.01), isTrue);
    });

    test('an undiscounted sale is never gated', () {
      const t = OverrideThresholds(discountPercent: 10, refundAmount: 500);
      expect(t.requires(OverrideAction.discount, 0), isFalse);
      expect(t.requires(OverrideAction.refund, 0), isFalse);
    });

    test('a manager at the till is never prompted', () {
      const t = OverrideThresholds(discountPercent: 20, selfAuthorizes: true);
      expect(t.requires(OverrideAction.discount, 90), isFalse);
    });

    test('an unset limit gates nothing', () {
      const t = OverrideThresholds();
      expect(t.requires(OverrideAction.discount, 99), isFalse);
      expect(t.requires(OverrideAction.refund, 1e9), isFalse);
      expect(t.requires(OverrideAction.noSale, 0), isFalse);
    });

    test('no-sale is a flag, not a figure', () {
      expect(
        const OverrideThresholds(noSale: true).requires(OverrideAction.noSale, 0),
        isTrue,
      );
      expect(
        const OverrideThresholds(noSale: false).requires(OverrideAction.noSale, 0),
        isFalse,
      );
    });

    test('unreachable limits gate nothing, so a till keeps selling', () {
      // Not knowing must never stop a sale: the server is still the authority,
      // and the preflight is a courtesy to the cashier.
      expect(
        OverrideThresholds.unknown.requires(OverrideAction.discount, 99),
        isFalse,
      );
    });

    test('tells "not told yet" apart from "gates nothing"', () {
      // A till that opened offline must be asked again before the next
      // discounted sale; a store that genuinely gates nothing must not be.
      expect(OverrideThresholds.unknown.known, isFalse);
      expect(
        OverrideThresholds.fromJson({
          'discountPercent': null,
          'refundAmount': null,
          'payOutAmount': null,
          'noSale': null,
        }).known,
        isTrue,
      );
    });

    test('reads the limits off the wire', () {
      final t = OverrideThresholds.fromJson({
        'discountPercent': 15,
        'refundAmount': '250.5',
        'payOutAmount': null,
        'noSale': true,
        'selfAuthorizes': false,
      });
      expect(t.discountPercent, 15);
      expect(t.refundAmount, 250.5);
      expect(t.payOutAmount, isNull);
      expect(t.noSale, isTrue);
    });
  });

  group('the percentage the server gates on', () {
    test('matches the server, which divides by the GROSS subtotal', () {
      // s-back/src/services/override-rules.ts: discountPercentOf(discount,
      // cartSubtotal), where cartSubtotal is the sum of price x qty.
      expect(discountPercentOf(40, 100), 40);
      expect(discountPercentOf(0, 100), 0);
      expect(discountPercentOf(33.33, 99.99), 33.33);
    });

    test('a discount on nothing is all of it', () {
      expect(discountPercentOf(10, 0), 100);
      expect(discountPercentOf(0, 0), 0);
    });

    test('cannot exceed the basket', () {
      expect(discountPercentOf(500, 100), 100);
    });

    test('survives figures that are not numbers', () {
      expect(discountPercentOf(double.nan, 100), 0);
      expect(discountPercentOf(10, double.infinity), 0);
    });
  });

  group('a sale the server will not take without an approval', () {
    /// A server that refuses the discount the way the real one does.
    Future<SalesRepository> refusingRepo() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.statusCode = 403;
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({
            'message': 'A manager must approve a discount this large.',
            'requiresOverride': 'discount',
            'amount': 40,
          }),
        );
        await req.response.close();
      });
      final api = ApiClient(
        baseUrl: 'http://${server.address.host}:${server.port}/api',
        tokenProvider: () async => 't',
      );
      return SalesRepository(
        api: api,
        db: db,
        products: ProductsRepository(api: api, db: db),
      );
    }

    test('is parked where it can be seen, not retried for ever', () async {
      final repo = await refusingRepo();
      await ringUpDiscountedSale(repo);

      final entry = (await db.dueSyncEntries(now: 1 << 62)).single;
      final result = await repo.pushQueueEntry(entry);

      expect(result, PushResult.deadLettered);
      expect(await db.deadLetterCount(), 1);
      // Gone from the live queue: it cannot succeed, so it must not keep the
      // drain busy behind it either.
      expect(await db.pendingSyncCount(), 0);
    });

    test('says what it is waiting for, in words a shopkeeper reads', () async {
      final repo = await refusingRepo();
      await ringUpDiscountedSale(repo);
      final entry = (await db.dueSyncEntries(now: 1 << 62)).single;
      await repo.pushQueueEntry(entry);

      final parked = await db.deadLetterEntries(limit: 10);
      expect(parked.single.lastError, contains('Needs a manager'));
    });

    test('a refund the server refuses parks the same way', () async {
      // Returns ride the same push path, and the server gates a large refund
      // exactly as it gates a large discount
      // (s-back/src/controllers/returns.controller.ts:112). A refund looping
      // for ever would be money out of the drawer that the books never see.
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.statusCode = 403;
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({
            'message': 'A manager must approve a refund this large.',
            'requiresOverride': 'refund',
            'amount': 400,
          }),
        );
        await req.response.close();
      });
      final api = ApiClient(
        baseUrl: 'http://${server.address.host}:${server.port}/api',
        tokenProvider: () async => 't',
      );
      final repo = SalesRepository(
        api: api,
        db: db,
        products: ProductsRepository(api: api, db: db),
      );

      await db.enqueueSync(
        SyncQueueCompanion.insert(
          endpoint: '/returns',
          bodyJson: '{"id":"r1","refundAmount":400}',
          refKey: const Value('return-r1'),
          idempotencyKey: const Value('r1'),
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );

      final entry = (await db.dueSyncEntries(now: 1 << 62)).single;
      expect(await repo.pushQueueEntry(entry), PushResult.deadLettered);
      expect(await db.deadLetterCount(), 1);
    });

    test('the sale itself is still on the books locally', () async {
      // Parked means "the server has not taken this yet", never "the sale did
      // not happen". The cashier took the money.
      final repo = await refusingRepo();
      final sale = await ringUpDiscountedSale(repo);
      final entry = (await db.dueSyncEntries(now: 1 << 62)).single;
      await repo.pushQueueEntry(entry);

      expect(await db.saleById(sale.transactionId), isNotNull);
    });
  });

  group('the approval travels with the return', () {
    test('an approved refund sends the id the server spends', () {
      final record = ReturnRecord(
        id: 'r1',
        originalSaleId: 'SALE-1',
        timestamp: DateTime.now().toUtc().toIso8601String(),
        returnedItems: const [],
        subtotalAmount: 100,
        taxAmount: 16,
        refundAmount: 116,
        refundMethod: 'Cash',
        overrideId: 'OVR-456',
      );
      expect(record.toJson()['overrideId'], 'OVR-456');
    });

    test('an ordinary refund sends no such key at all', () {
      final record = ReturnRecord(
        id: 'r1',
        originalSaleId: 'SALE-1',
        timestamp: DateTime.now().toUtc().toIso8601String(),
        returnedItems: const [],
        subtotalAmount: 10,
        taxAmount: 0,
        refundAmount: 10,
        refundMethod: 'Cash',
      );
      expect(record.toJson().containsKey('overrideId'), isFalse);
    });

    test('the refund gate reads the money, not a percentage', () {
      // A discount is gated on a percentage and a refund on an amount. Mixing
      // the two would gate a K50 refund against a 20 "percent" limit.
      const t = OverrideThresholds(discountPercent: 20, refundAmount: 500);
      expect(t.requires(OverrideAction.refund, 450), isFalse);
      expect(t.requires(OverrideAction.refund, 500), isTrue);
      expect(t.requires(OverrideAction.refund, 500.01), isTrue);
    });
  });

  group('what the till shows a customer getting money back', () {
    test('is the figure the server will actually pay', () {
      // The till used to refund tax in proportion to the stored subtotal. On
      // this sale — bread 100 standard, maize 50 zero-rated, charged 166 —
      // that gave back 58.00 for the maize instead of 50.00.
      final refund = refundForSale(
        soldLines: const [
          SoldLine(productId: 'bread', price: 100, quantity: 1),
          SoldLine(
            productId: 'maize',
            price: 50,
            quantity: 1,
            taxClass: 'zero',
          ),
        ],
        returnedQuantities: const {'maize': 1},
        saleSubtotal: 150,
        saleTotal: 166,
        deliveryFee: 0,
        alreadyRefunded: 0,
        taxBreakdown: const [SaleTaxRow(taxClass: 'standard', ratePct: 16)],
        storeRatePct: 16,
      );
      expect(refund.amount, 50);
      expect(refund.tax, 0);
    });
  });

  group('the approval travels with the sale', () {
    test('an approved sale sends the id the server spends', () {
      final api = ApiClient(baseUrl: 'http://127.0.0.1:1/api', tokenProvider: () async => 't');
      final repo = SalesRepository(
        api: api,
        db: db,
        products: ProductsRepository(api: api, db: db),
      );
      final sale = repo.buildSale(
        cart: const [],
        subtotal: 100,
        tax: 0,
        discount: 40,
        total: 60,
        amountPaid: 60,
        paymentStatus: 'paid',
        overrideId: 'OVR-123',
      );
      expect(sale.overrideId, 'OVR-123');
      expect(sale.toJson()['overrideId'], 'OVR-123');
    });

    test('an ordinary sale sends no such key at all', () {
      final api = ApiClient(baseUrl: 'http://127.0.0.1:1/api', tokenProvider: () async => 't');
      final repo = SalesRepository(
        api: api,
        db: db,
        products: ProductsRepository(api: api, db: db),
      );
      final sale = repo.buildSale(
        cart: const [],
        subtotal: 100,
        tax: 0,
        discount: 0,
        total: 100,
        amountPaid: 100,
        paymentStatus: 'paid',
      );
      expect(sale.toJson().containsKey('overrideId'), isFalse);
    });
  });
}
