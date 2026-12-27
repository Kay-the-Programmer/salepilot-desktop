import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'app_database.g.dart';

@DataClassName('ProductRow')
class Products extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get sku => text()();
  TextColumn get barcode => text().nullable()();
  TextColumn get categoryId => text().nullable()();
  RealColumn get price => real()();
  RealColumn get costPrice => real().nullable()();
  RealColumn get stock => real()();
  TextColumn get status => text().withDefault(const Constant('active'))();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get unitOfMeasure => text().withDefault(const Constant('unit'))();
  TextColumn get imageUrlsJson => text().withDefault(const Constant('[]'))();
  TextColumn get brand => text().nullable()();
  RealColumn get reorderPoint => real().nullable()();
  IntColumn get unitsPerBox => integer().nullable()();
  RealColumn get boxCost => real().nullable()();
  TextColumn get updatedAt => text().nullable()();

  /// Does this item hold stock?
  ///
  /// False for a restaurant's made-to-order food: there is nothing to count,
  /// so the till must not refuse to sell it and the sale must not decrement
  /// anything. Defaults to true, which is what every product did before the
  /// column existed.
  BoolColumn get trackStock => boolean().withDefault(const Constant(true))();

  /// How this product is taxed: 'standard', 'zero' or 'exempt'.
  ///
  /// Held locally because the till computes the tax on a basket offline, and a
  /// basket mixing zero-rated staples with standard-rated goods is taxed line
  /// by line. Defaults to standard, which is what every product was taxed as
  /// before the column existed.
  TextColumn get taxClass => text().withDefault(const Constant('standard'))();

  /// What the item is: 'stock', 'made_to_order', 'ingredient' or 'room'. Null
  /// until the next catalog pull from a server that says.
  TextColumn get itemKind => text().nullable()();

  /// Wholesale selling: the wholesale price, quantity breaks and packs, held
  /// so the till prices a wholesale basket offline exactly as the server will.
  RealColumn get wholesalePrice => real().nullable()();
  TextColumn get priceTiersJson => text().withDefault(const Constant('[]'))();
  TextColumn get sellPacksJson => text().withDefault(const Constant('[]'))();

  /// Shared by the sizes and colours of one thing, so they are not taken for
  /// the same product entered twice.
  TextColumn get variantGroupId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('CategoryRow')
class Categories extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get parentId => text().nullable()();

  /// Position on a restaurant's menu — Starters before Desserts, never
  /// alphabetical. Retail stores leave it at 0 and sort by name.
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  BoolColumn get isHidden => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('CustomerRow')
class Customers extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get email => text().nullable()();
  TextColumn get phone => text().nullable()();
  RealColumn get storeCredit => real().withDefault(const Constant(0))();
  RealColumn get accountBalance => real().withDefault(const Constant(0))();
  BoolColumn get isWholesale => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('SettingsRow')
class SettingsKv extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

@DataClassName('SaleRow')
class Sales extends Table {
  TextColumn get transactionId => text()();
  TextColumn get timestamp => text()();
  TextColumn get payloadJson => text()();
  RealColumn get total => real()();
  TextColumn get customerName => text().nullable()();
  IntColumn get synced =>
      integer().withDefault(const Constant(0))(); // 0 = no, 1 = yes

  @override
  Set<Column> get primaryKey => {transactionId};
}

@DataClassName('SyncQueueRow')
class SyncQueue extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get endpoint => text()();
  TextColumn get method => text().withDefault(const Constant('POST'))();
  TextColumn get bodyJson => text()();
  TextColumn get refKey => text().nullable()(); // e.g. sale transactionId
  // Stable key sent as X-Idempotency-Key so a retry after a lost response
  // doesn't create a duplicate server-side.
  TextColumn get idempotencyKey => text().nullable()();
  IntColumn get retries => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get nextAttemptAt => integer().withDefault(const Constant(0))();
  // 1 = parked: permanently failed (bad payload) or exhausted retries. Excluded
  // from the active queue so it can't wedge later entries; surfaced for review.
  IntColumn get deadLetter => integer().withDefault(const Constant(0))();
}

@DataClassName('HeldSaleRow')
class HeldSales extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get cartJson => text()();
  IntColumn get createdAt => integer()();
  TextColumn get note => text().nullable()();
}

/// One product in the active cycle-count session. The whole table is the
/// session: a non-empty table means a count is in progress.
@DataClassName('StockTakeItemRow')
class StockTakeItems extends Table {
  TextColumn get productId => text()();
  TextColumn get productName => text()();
  TextColumn get productSku => text()();
  RealColumn get expectedQty => real()();
  RealColumn get countedQty => real().nullable()(); // null = not yet counted
  TextColumn get unitOfMeasure => text().withDefault(const Constant('unit'))();
  IntColumn get sessionStartedAt => integer()();

  @override
  Set<Column> get primaryKey => {productId};
}

/// Local audit log of stock changes (adjustments + received shipments).
@DataClassName('StockMovementRow')
class StockMovements extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get productId => text()();
  TextColumn get productName => text()();
  RealColumn get delta => real()();
  RealColumn get previousStock => real()();
  RealColumn get newStock => real()();
  TextColumn get reason => text()();
  IntColumn get createdAt => integer()();
  IntColumn get synced => integer().withDefault(const Constant(0))();
}

/// Expenses recorded on this till. Kept locally so the cashier can see what
/// they entered (and that it's still queued) while offline — the server is the
/// system of record once the queued POST lands.
@DataClassName('ExpenseRow')
class Expenses extends Table {
  TextColumn get id => text()(); // client-generated, doubles as idempotency key
  TextColumn get date => text()(); // yyyy-MM-dd
  TextColumn get description => text()();
  RealColumn get amount => real()();
  TextColumn get expenseAccountId => text()();
  TextColumn get expenseAccountName => text()();
  TextColumn get paymentAccountId => text()();
  TextColumn get paymentAccountName => text()();
  TextColumn get category => text().nullable()();
  TextColumn get reference => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get synced => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(
  tables: [
    Products,
    Categories,
    Customers,
    SettingsKv,
    Sales,
    SyncQueue,
    HeldSales,
    StockTakeItems,
    StockMovements,
    Expenses,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// [storeId] scopes the cache file — see [_open]. Null while signed out.
  AppDatabase({String? storeId}) : super(_open(storeId));
  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 9;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(products, products.unitsPerBox);
        await m.addColumn(products, products.boxCost);
        await m.createTable(stockTakeItems);
        await m.createTable(stockMovements);
      }
      if (from < 3) {
        await m.addColumn(syncQueue, syncQueue.idempotencyKey);
        await m.addColumn(syncQueue, syncQueue.deadLetter);
      }
      if (from < 4) {
        await m.createTable(expenses);
      }
      if (from < 5) {
        // Hospitality: made-to-order items, and menu sections in a deliberate
        // order. Both carry defaults, so an existing till keeps behaving
        // exactly as it did.
        await m.addColumn(products, products.trackStock);
        await m.addColumn(categories, categories.sortOrder);
        await m.addColumn(categories, categories.isHidden);
      }
      if (from < 6) {
        // Per-product tax classes. The default matches how every product was
        // already being taxed, so an existing till's totals do not move until
        // the catalog actually says a product is zero-rated or exempt.
        await m.addColumn(products, products.taxClass);
      }
      if (from < 7) {
        // Ingredients: kitchen stock the till must not offer for sale.
        await m.addColumn(products, products.itemKind);
      }
      if (from < 8) {
        // Wholesale selling. Empty until the next catalog pull, so a retail
        // shop's till prices exactly as it did.
        await m.addColumn(products, products.wholesalePrice);
        await m.addColumn(products, products.priceTiersJson);
        await m.addColumn(products, products.sellPacksJson);
        await m.addColumn(customers, customers.isWholesale);
      }
      if (from < 9) {
        await m.addColumn(products, products.variantGroupId);
      }
    },
    beforeOpen: (details) async {
      // Durability for a till that can lose power mid-sale: WAL keeps the
      // database readable and recoverable after an unclean shutdown, and
      // FULL sync means a committed sale has actually reached the disk
      // before the UI says "paid".
      await customStatement('PRAGMA journal_mode = WAL');
      await customStatement('PRAGMA synchronous = FULL');
      await customStatement('PRAGMA foreign_keys = ON');
      // Any change to a list's rows drops the version saved with them, so no
      // write, present or future, can leave a version vouching for rows the
      // server never sent. A pull saves its version after its rows.
      for (final list in const ['products', 'customers', 'categories']) {
        for (final event in const ['INSERT', 'UPDATE', 'DELETE']) {
          await customStatement(
            'CREATE TRIGGER IF NOT EXISTS ${list}_${event.toLowerCase()}_drops_version '
            'AFTER $event ON $list BEGIN '
            "DELETE FROM settings_kv WHERE key = '${_versionKey(list)}'; END",
          );
        }
      }
    },
  );

  // ---- Products ----
  Future<List<ProductRow>> allActiveProducts() =>
      (select(products)
            ..where((p) => p.status.equals('active'))
            ..orderBy([(p) => OrderingTerm(expression: p.name)]))
          .get();

  Stream<List<ProductRow>> watchActiveProducts() =>
      (select(products)
            ..where((p) => p.status.equals('active'))
            ..orderBy([(p) => OrderingTerm(expression: p.name)]))
          .watch();

  Stream<List<ProductRow>> watchAllProducts() => (select(
    products,
  )..orderBy([(p) => OrderingTerm(expression: p.name)])).watch();

  Future<ProductRow?> productById(String id) =>
      (select(products)..where((p) => p.id.equals(id))).getSingleOrNull();

  /// Partial update — only the columns set on [changes] are written.
  Future<void> updateProductRow(String id, ProductsCompanion changes) =>
      (update(products)..where((p) => p.id.equals(id))).write(changes);

  Future<void> deleteProductById(String id) =>
      (delete(products)..where((p) => p.id.equals(id))).go();

  Future<ProductRow?> findProductByBarcodeOrSku(String code) async {
    final q = select(products)
      ..where(
        (p) =>
            p.status.equals('active') &
            (p.barcode.equals(code) | p.sku.equals(code)),
      )
      ..limit(1);
    final rows = await q.get();
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> upsertProducts(List<Insertable<ProductRow>> rows) async {
    await batch((b) {
      b.insertAllOnConflictUpdate(products, rows);
    });
  }

  /// How many saved products came from the server.
  Future<int> serverProductCount() async {
    final count = countAll();
    final query = selectOnly(products)
      ..addColumns([count])
      ..where(products.id.like('local-%').not());
    return (await query.getSingle()).read(count) ?? 0;
  }

  Future<void> clearProducts() => delete(products).go();

  /// Ids of products with a live queued mutation. A server pull must not
  /// overwrite these — the local value is newer than anything the server can
  /// tell us until the queue drains.
  Future<Set<String>> pendingMutatedProductIds() async {
    final rows =
        await (select(syncQueue)..where(
              (q) => q.deadLetter.equals(0) & q.endpoint.like('/products/%'),
            ))
            .get();
    final ids = <String>{};
    for (final r in rows) {
      final parts = r.endpoint.split('/');
      if (parts.length >= 3 && parts[2].isNotEmpty) ids.add(parts[2]);
    }
    return ids;
  }

  /// Drop products the server no longer has. Locally-created (`local-*`) rows
  /// and anything with a queued mutation are kept — they aren't on the server
  /// *yet*, which is not the same as deleted.
  Future<int> deleteProductsAbsentFrom(
    Set<String> serverIds, {
    Set<String> keepIds = const {},
  }) {
    return (delete(products)..where(
          (p) =>
              p.id.isNotIn(serverIds.toList()) &
              p.id.isNotIn(keepIds.toList()) &
              p.id.like('local-%').not(),
        ))
        .go();
  }

  // ---- Categories ----
  Future<List<CategoryRow>> allCategories() => select(categories).get();
  Stream<List<CategoryRow>> watchCategories() => select(categories).watch();
  Future<void> upsertCategories(List<Insertable<CategoryRow>> rows) async {
    await batch((b) => b.insertAllOnConflictUpdate(categories, rows));
  }

  // ---- Customers ----
  Future<List<CustomerRow>> allCustomers() => select(customers).get();
  Stream<List<CustomerRow>> watchCustomers() => select(customers).watch();
  Future<void> upsertCustomers(List<Insertable<CustomerRow>> rows) async {
    await batch((b) => b.insertAllOnConflictUpdate(customers, rows));
  }

  // ---- Settings KV ----
  Future<String?> getSetting(String key) async {
    final row = await (select(
      settingsKv,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setSetting(String key, String value) async {
    await into(settingsKv).insertOnConflictUpdate(
      SettingsKvCompanion.insert(key: key, value: value),
    );
  }

  // ---- List versions ----
  static String _versionKey(String list) => 'list_version:$list';

  /// Which version of [list] the saved rows are, as the server named it, or
  /// null when they cannot be vouched for. [viewer] is who is asking (user and
  /// role): the server answers people differently, so one person's copy says
  /// nothing about another's. The shop needs no mention; the file is the shop.
  Future<String?> savedVersion(String list, String? viewer) async {
    if (viewer == null) return null;
    final raw = await getSetting(_versionKey(list));
    if (raw == null) return null;
    try {
      final saved = jsonDecode(raw) as Map<String, dynamic>;
      // An update that adds a column needs the rows downloaded again to fill it.
      if (saved['viewer'] != viewer || saved['schema'] != schemaVersion) return null;
      return saved['version'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Save the version of the rows just written. Call it after them and in the
  /// same transaction. With no version, or nobody to file it under, the old one
  /// is dropped and the list is downloaded in full next time.
  Future<void> saveVersion(String list, {String? viewer, String? version}) async {
    if (viewer == null || version == null) {
      await (delete(settingsKv)..where((t) => t.key.equals(_versionKey(list)))).go();
      return;
    }
    await setSetting(
      _versionKey(list),
      jsonEncode({'version': version, 'viewer': viewer, 'schema': schemaVersion}),
    );
  }

  // ---- Sales ----
  Future<void> insertSale(SalesCompanion sale) => into(sales).insert(sale);

  Future<SaleRow?> saleById(String transactionId) => (select(
    sales,
  )..where((s) => s.transactionId.equals(transactionId))).getSingleOrNull();

  /// Cache a sale the server told us about.
  ///
  /// Callers decide whether the server's copy should win — see
  /// `SalesRepository.openReceivables`, which keeps the local copy while it
  /// holds a payment the server hasn't confirmed yet.
  Future<void> cacheServerSale(SalesCompanion sale) =>
      into(sales).insertOnConflictUpdate(sale);

  Future<void> markSaleSynced(String transactionId) =>
      (update(sales)..where((t) => t.transactionId.equals(transactionId)))
          .write(const SalesCompanion(synced: Value(1)));

  Future<List<SaleRow>> recentSales({int limit = 50}) =>
      (select(sales)
            ..orderBy([
              (s) => OrderingTerm(
                expression: s.timestamp,
                mode: OrderingMode.desc,
              ),
            ])
            ..limit(limit))
          .get();

  Stream<List<SaleRow>> watchAllSales() =>
      (select(sales)..orderBy([
            (s) =>
                OrderingTerm(expression: s.timestamp, mode: OrderingMode.desc),
          ]))
          .watch();

  // ---- Sync queue ----
  Future<int> enqueueSync(SyncQueueCompanion entry) =>
      into(syncQueue).insert(entry);

  Future<List<SyncQueueRow>> dueSyncEntries({
    required int now,
    int limit = 20,
  }) =>
      (select(syncQueue)
            ..where(
              (q) =>
                  q.nextAttemptAt.isSmallerOrEqualValue(now) &
                  q.deadLetter.equals(0),
            )
            // Two written in the same millisecond still go in order.
            ..orderBy([
              (q) => OrderingTerm(expression: q.createdAt),
              (q) => OrderingTerm(expression: q.id),
            ])
            ..limit(limit))
          .get();

  /// Changes to a product the server refused, newest first.
  Future<List<SyncQueueRow>> refusedProductEntries(
    String productId, {
    required int after,
  }) =>
      (select(syncQueue)
            ..where(
              (q) =>
                  q.deadLetter.equals(1) &
                  q.id.isBiggerThanValue(after) &
                  (q.endpoint.equals('/products/$productId') |
                      q.endpoint.like('/products/$productId/%')),
            )
            ..orderBy([(q) => OrderingTerm.desc(q.id)]))
          .get();

  Future<int> lastSyncEntryId() async {
    final top = syncQueue.id.max();
    final row = await (selectOnly(syncQueue)..addColumns([top])).getSingle();
    return row.read(top) ?? 0;
  }

  /// The id the server gave a product that was added offline.
  Future<String> serverProductId(String id) async =>
      id.startsWith('local-') ? await getSetting('sync:id:$id') ?? id : id;

  /// Count of live (not dead-lettered) queue entries waiting to sync.
  Future<int> pendingSyncCount() async {
    final count = countAll();
    final query = selectOnly(syncQueue)
      ..addColumns([count])
      ..where(syncQueue.deadLetter.equals(0));
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// Count of dead-lettered product mutations (stock adjustments, edits) — the
  /// ones the operator thinks synced but didn't. Surfaced in the Inventory bar.
  Future<int> failedProductMutationCount() async {
    final count = countAll();
    final query = selectOnly(syncQueue)
      ..addColumns([count])
      ..where(
        syncQueue.deadLetter.equals(1) & syncQueue.endpoint.like('/products%'),
      );
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  /// Every sale that hasn't been confirmed by the server yet — the ledger the
  /// recovery pass rebuilds the queue from, so a sale survives even if its
  /// queue entry is lost.
  Future<List<SaleRow>> unsyncedSales({int limit = 500}) =>
      (select(sales)
            ..where((s) => s.synced.equals(0))
            ..orderBy([(s) => OrderingTerm(expression: s.timestamp)])
            ..limit(limit))
          .get();

  /// Any queue entry for a ref key, parked ones included.
  Future<SyncQueueRow?> anyEntryForRefKey(String refKey) =>
      (select(syncQueue)
            ..where((q) => q.refKey.equals(refKey))
            ..limit(1))
          .getSingleOrNull();

  /// Un-park entries whose endpoint matches [prefix] and let them run again.
  /// Used at startup to rescue money movements parked by an earlier build.
  Future<int> reviveParkedEntries(String prefix) async {
    return (update(syncQueue)
          ..where((q) => q.deadLetter.equals(1) & q.endpoint.like('$prefix%')))
        .write(
          const SyncQueueCompanion(
            deadLetter: Value(0),
            retries: Value(0),
            nextAttemptAt: Value(0),
          ),
        );
  }

  /// Live entries that have failed repeatedly — surfaced as "needs attention"
  /// so a sale that keeps bouncing can't sit unnoticed behind a "pending" label.
  Future<int> strugglingEntryCount({int minRetries = 5}) async {
    final count = countAll();
    final query = selectOnly(syncQueue)
      ..addColumns([count])
      ..where(
        syncQueue.deadLetter.equals(0) &
            syncQueue.retries.isBiggerOrEqualValue(minRetries),
      );
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  Future<SyncQueueRow?> syncEntryById(int id) =>
      (select(syncQueue)..where((q) => q.id.equals(id))).getSingleOrNull();

  /// The live (not dead-lettered) queue entry for a ref key, if any. Used to
  /// hold back mutations that address a product whose create hasn't landed yet.
  Future<SyncQueueRow?> liveEntryForRefKey(String refKey) =>
      (select(syncQueue)
            ..where((q) => q.refKey.equals(refKey) & q.deadLetter.equals(0))
            ..limit(1))
          .getSingleOrNull();

  /// Rewrite a provisional `local-*` product id to the id the server assigned
  /// once its queued create lands: the product row, its movement history and
  /// any still-queued mutations that address it by the old id.
  Future<void> remapProductId(String localId, String serverId) async {
    if (localId == serverId) return;
    await transaction(() async {
      // The server row may already have been pulled — drop it before renaming
      // so the rename can't collide on the primary key.
      await (delete(products)..where((p) => p.id.equals(serverId))).go();
      await customUpdate(
        'UPDATE products SET id = ? WHERE id = ?',
        variables: [
          Variable.withString(serverId),
          Variable.withString(localId),
        ],
        updates: {products},
      );
      await customUpdate(
        'UPDATE stock_movements SET product_id = ? WHERE product_id = ?',
        variables: [
          Variable.withString(serverId),
          Variable.withString(localId),
        ],
        updates: {stockMovements},
      );
      await customUpdate(
        'UPDATE stock_take_items SET product_id = ? WHERE product_id = ?',
        variables: [
          Variable.withString(serverId),
          Variable.withString(localId),
        ],
        updates: {stockTakeItems},
      );
      await customUpdate(
        "UPDATE sync_queue SET endpoint = replace(endpoint, ?, ?) WHERE endpoint LIKE ?",
        variables: [
          Variable.withString('/$localId'),
          Variable.withString('/$serverId'),
          Variable.withString('%/$localId%'),
        ],
        updates: {syncQueue},
      );
      // A sale names the products in it. Left with the id only this till knew,
      // a paid sale was refused by the server for good.
      for (final (table, column) in const [
        ('sync_queue', 'body_json'),
        ('sales', 'payload_json'),
        ('held_sales', 'cart_json'),
      ]) {
        await customUpdate(
          'UPDATE $table SET $column = replace($column, ?, ?) '
          'WHERE instr($column, ?) > 0',
          variables: [
            Variable.withString(localId),
            Variable.withString(serverId),
            Variable.withString(localId),
          ],
          updates: {syncQueue, sales, heldSales},
        );
      }
      // For a basket that was already open when it landed.
      await setSetting('sync:id:$localId', serverId);
    });
  }

  Future<int> deadLetterCount() async {
    final count = countAll();
    final query = selectOnly(syncQueue)
      ..addColumns([count])
      ..where(syncQueue.deadLetter.equals(1));
    final row = await query.getSingle();
    return row.read(count) ?? 0;
  }

  Future<List<SyncQueueRow>> deadLetterEntries({int limit = 100}) =>
      (select(syncQueue)
            ..where((q) => q.deadLetter.equals(1))
            ..orderBy([(q) => OrderingTerm(expression: q.createdAt)])
            ..limit(limit))
          .get();

  Future<void> markDeadLetter(int id, String error) =>
      (update(syncQueue)..where((t) => t.id.equals(id))).write(
        SyncQueueCompanion(deadLetter: const Value(1), lastError: Value(error)),
      );

  /// Re-arm all dead-lettered entries for another attempt (manual retry).
  Future<void> retryDeadLetters() async {
    await (update(syncQueue)..where((t) => t.deadLetter.equals(1))).write(
      const SyncQueueCompanion(
        deadLetter: Value(0),
        retries: Value(0),
        nextAttemptAt: Value(0),
      ),
    );
  }

  Future<void> deleteSyncEntry(int id) =>
      (delete(syncQueue)..where((t) => t.id.equals(id))).go();

  Future<void> updateSyncFailure(
    int id,
    String error,
    int nextAttemptAt,
  ) async {
    await (update(syncQueue)..where((t) => t.id.equals(id))).write(
      SyncQueueCompanion(
        retries: const Value.absent(),
        lastError: Value(error),
        nextAttemptAt: Value(nextAttemptAt),
      ),
    );
    await customUpdate(
      'UPDATE sync_queue SET retries = retries + 1 WHERE id = ?',
      variables: [Variable.withInt(id)],
      updates: {syncQueue},
    );
  }

  // ---- Held sales ----
  Future<int> addHeldSale(String cartJson, {String? note}) {
    return into(heldSales).insert(
      HeldSalesCompanion.insert(
        cartJson: cartJson,
        createdAt: DateTime.now().millisecondsSinceEpoch,
        note: Value(note),
      ),
    );
  }

  Future<List<HeldSaleRow>> listHeldSales() =>
      (select(heldSales)..orderBy([
            (h) =>
                OrderingTerm(expression: h.createdAt, mode: OrderingMode.desc),
          ]))
          .get();

  Stream<List<HeldSaleRow>> watchHeldSales() =>
      (select(heldSales)..orderBy([
            (h) =>
                OrderingTerm(expression: h.createdAt, mode: OrderingMode.desc),
          ]))
          .watch();

  Future<void> removeHeldSale(int id) =>
      (delete(heldSales)..where((t) => t.id.equals(id))).go();

  // ---- Stock take (cycle count) ----
  Stream<List<StockTakeItemRow>> watchStockTakeItems() => (select(
    stockTakeItems,
  )..orderBy([(t) => OrderingTerm(expression: t.productName)])).watch();

  Future<List<StockTakeItemRow>> allStockTakeItems() => (select(
    stockTakeItems,
  )..orderBy([(t) => OrderingTerm(expression: t.productName)])).get();

  Future<void> seedStockTakeItems(
    List<Insertable<StockTakeItemRow>> rows,
  ) async {
    await transaction(() async {
      await delete(stockTakeItems).go();
      await batch((b) => b.insertAll(stockTakeItems, rows));
    });
  }

  /// A count is right for the moment it was made, so what the app had just then
  /// ([expected]) is kept beside it.
  Future<void> recordStockTakeCount(
    String productId,
    double counted, {
    double? expected,
  }) => (update(stockTakeItems)..where((t) => t.productId.equals(productId)))
      .write(
        StockTakeItemsCompanion(
          countedQty: Value(counted),
          expectedQty: Value.absentIfNull(expected),
        ),
      );

  Future<void> clearStockTakeItem(String productId) =>
      (update(stockTakeItems)..where((t) => t.productId.equals(productId)))
          .write(const StockTakeItemsCompanion(countedQty: Value(null)));

  Future<void> clearStockTakeItems() => delete(stockTakeItems).go();

  // ---- Expenses ----
  Future<void> insertExpense(ExpensesCompanion expense) =>
      into(expenses).insert(expense);

  Stream<List<ExpenseRow>> watchExpenses({int limit = 50}) =>
      (select(expenses)
            ..orderBy([
              (e) => OrderingTerm(
                expression: e.createdAt,
                mode: OrderingMode.desc,
              ),
            ])
            ..limit(limit))
          .watch();

  Future<void> markExpenseSynced(String id) =>
      (update(expenses)..where((e) => e.id.equals(id))).write(
        const ExpensesCompanion(synced: Value(1)),
      );

  /// Total recorded on this device today — the "petty cash out" figure the
  /// cashier is asked about at close of day.
  Future<double> expenseTotalSince(int sinceEpochMs) async {
    final sum = expenses.amount.sum();
    final query = selectOnly(expenses)
      ..addColumns([sum])
      ..where(expenses.createdAt.isBiggerOrEqualValue(sinceEpochMs));
    final row = await query.getSingle();
    return row.read(sum) ?? 0;
  }

  // ---- Stock movements (local audit log) ----
  Future<int> insertStockMovement(StockMovementsCompanion movement) =>
      into(stockMovements).insert(movement);

  Stream<List<StockMovementRow>> watchStockMovements({
    int limit = 100,
    String? productId,
  }) {
    final q = select(stockMovements)
      ..orderBy([
        (m) => OrderingTerm(expression: m.createdAt, mode: OrderingMode.desc),
      ])
      ..limit(limit);
    if (productId != null) {
      q.where((m) => m.productId.equals(productId));
    }
    return q.watch();
  }
}

/// The cache file for one store.
///
/// Every table here is a cache of ONE tenant's data, and none of them carry a
/// store id — so a machine that has signed into two stores cannot be allowed to
/// share a file between them, or the second store reads the first's products,
/// customers and open invoices. Keeping a file per store also means the pending
/// sync queue travels with its own store: switching away parks that store's
/// undrained sales instead of destroying them, and switching back resumes them.
LazyDatabase _open(String? storeId) {
  return LazyDatabase(() async {
    final dir = await getApplicationSupportDirectory();
    final legacy = File(p.join(dir.path, kLegacyDatabaseFile));

    // Signed out, so there is no tenant to scope to. This goes to its own
    // scratch file rather than the legacy name: creating an empty file there
    // would leave the next store to sign in adopting it as inherited data.
    if (storeId == null || storeId.trim().isEmpty) {
      return NativeDatabase.createInBackground(
        File(p.join(dir.path, 'salepilot-signed-out.sqlite')),
      );
    }

    final dbFile = File(p.join(dir.path, databaseFileNameFor(storeId)));

    // One-time adoption for tills upgrading from the single-file layout. The
    // legacy file holds whatever store was last signed in, which is the store
    // opening it now — the app restarts into its existing session. Renaming
    // rather than starting empty is what keeps their cached data AND, far more
    // importantly, any sale still sitting undrained in the sync queue.
    if (!dbFile.existsSync() && legacy.existsSync()) {
      await _adoptLegacyDatabase(legacy, dbFile);
    }

    return NativeDatabase.createInBackground(dbFile);
  });
}

/// The pre-per-store cache file. Adopted by the first store to open after the
/// upgrade; see [_open].
const String kLegacyDatabaseFile = 'salepilot.sqlite';

/// Cache file name for [storeId]. Store ids are server-generated slugs, but the
/// name still goes through a whitelist so nothing can ever escape the directory.
String databaseFileNameFor(String storeId) {
  final safe = storeId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  return 'salepilot-$safe.sqlite';
}

/// Move the legacy file — and the WAL/shm sidecars that hold its most recent
/// commits — onto the per-store name. A sidecar left behind would be matched
/// against the wrong database, so they move together or not at all.
Future<void> _adoptLegacyDatabase(File legacy, File target) async {
  try {
    for (final suffix in const ['', '-wal', '-shm']) {
      final from = File(legacy.path + suffix);
      if (!from.existsSync()) continue;
      await from.rename(target.path + suffix);
    }
  } catch (_) {
    // Adoption is best-effort: if the rename fails (file locked, permissions)
    // the store simply starts with an empty cache and re-pulls from the
    // server. Losing the cache is recoverable; reading another store's is not.
  }
}
