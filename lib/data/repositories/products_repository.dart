import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../api/api_client.dart';
import '../db/app_database.dart';
import '../models/product.dart';

const _uuid = Uuid();

/// settings_kv key holding the timestamp of the last successful catalog pull.
const kLastCatalogPullKey = 'sync:products:last_pull_at';

/// The reason a delivery is sent with. The server books goods bought only for
/// this exact text; anything else is recorded as stock that was found.
const receivingStockReason = 'Receiving Stock';

class ProductsRepository {
  ProductsRepository({required this.api, required this.db, this.viewer});
  final ApiClient api;
  final AppDatabase db;

  /// Who is signed in, as user and role. Without it nothing is remembered about
  /// versions and every pull downloads the list.
  final String? Function()? viewer;

  Stream<List<Product>> watchActive() {
    return db.watchActiveProducts().map((rows) => rows.map(_toModel).toList());
  }

  /// All products incl. archived — for the inventory list + dashboard.
  Stream<List<Product>> watchAll() {
    return db.watchAllProducts().map((rows) => rows.map(_toModel).toList());
  }

  /// Local audit log of stock movements (newest first).
  Stream<List<StockMovementRow>> watchStockMovements({int limit = 100, String? productId}) {
    return db.watchStockMovements(limit: limit, productId: productId);
  }

  Future<List<Product>> listActive() async {
    final rows = await db.allActiveProducts();
    return rows.map(_toModel).toList();
  }

  /// Refresh the catalog from the server. Returns the number of products the
  /// server has. Nothing is downloaded when it still has what was saved here.
  ///
  /// Reconciling, not replacing: rows the server sent are upserted, rows it no
  /// longer has are removed, and anything with an un-pushed local change is left
  /// alone (its local value is newer than the server's). The old clear-and-
  /// replace had to be skipped entirely whenever *any* product mutation was
  /// queued, which meant one stuck adjustment froze the whole catalog; and it
  /// blanked the list mid-refresh, so the grid flickered on every pull.
  ///
  /// Concurrent callers share one request — the POS, the inventory screen and
  /// the background refresh all land on the same in-flight future.
  Future<int> pullFromServer() {
    return _inFlightPull ??= _pullFromServer().whenComplete(() {
      _inFlightPull = null;
    });
  }

  Future<int>? _inFlightPull;

  Future<int> _pullFromServer() async {
    // Room nights are products so a stay can be rung up and posted to the
    // books, but they are not stock: no shelf, nothing to count, no reorder
    // point. This app has no Rooms screen and cannot settle a stay, so they
    // would only ever be a confusing line in the stock list.
    final asking = viewer?.call();
    final res = await api.getIfChanged(
      '/products?excludeRoomNights=true',
      version: await db.savedVersion('products', asking),
    );
    final count = res.unchanged
        ? await db.serverProductCount()
        : await _saveCatalog(_requireList(res.data), asking, res.version);
    await db.setSetting(kLastCatalogPullKey,
        DateTime.now().toUtc().toIso8601String());
    return count;
  }

  Future<int> _saveCatalog(List list, String? asking, String? version) =>
      db.transaction(() async {
    // Locally-modified products are excluded from the write-back so an
    // optimistic edit isn't visibly reverted while its push is still queued.
    final pending = await db.pendingMutatedProductIds();
    final serverIds = <String>{};
    final rows = list.where((j) {
      final id = (j is Map ? j['id'] : null)?.toString() ?? '';
      if (id.isNotEmpty) serverIds.add(id);
      return !pending.contains(id);
    }).map((j) {
      final p = Product.fromJson(Map<String, dynamic>.from(j as Map));
      return ProductsCompanion.insert(
        id: p.id,
        name: p.name,
        sku: p.sku,
        barcode: Value(p.barcode),
        categoryId: Value(p.categoryId),
        price: p.price,
        costPrice: Value(p.costPrice),
        stock: p.stock,
        status: Value(p.status),
        description: Value(p.description),
        unitOfMeasure: Value(p.unitOfMeasure),
        imageUrlsJson: Value(jsonEncode(p.imageUrls)),
        brand: Value(p.brand),
        reorderPoint: Value(p.reorderPoint),
        unitsPerBox: Value(p.unitsPerBox),
        boxCost: Value(p.boxCost),
        trackStock: Value(p.trackStock),
        taxClass: Value(p.taxClass),
        itemKind: Value(p.itemKind),
        wholesalePrice: Value(p.wholesalePrice),
        priceTiersJson: Value(jsonEncode(p.priceTiers)),
        sellPacksJson: Value(jsonEncode(p.sellPacks)),
        variantGroupId: Value(p.variantGroupId),
      );
    }).toList();
    await db.upsertProducts(rows);
    await db.deleteProductsAbsentFrom(serverIds, keepIds: pending);
    // Rows were skipped, so this is not the whole of that version. If one of
    // those edits is refused, only a full download puts the real figures back.
    await db.saveVersion('products',
        viewer: asking, version: pending.isEmpty ? version : null);
    return serverIds.length;
  });

  /// When the catalog last came back from the server (ISO-8601 UTC), or null if
  /// it never has on this device.
  Future<DateTime?> lastCatalogPull() async {
    final raw = await db.getSetting(kLastCatalogPullKey);
    return raw == null ? null : DateTime.tryParse(raw)?.toLocal();
  }

  /// Decrement local stock immediately after a sale; server reconciles later.
  Future<void> decrementLocalStock(Map<String, double> productIdToQty) async {
    if (productIdToQty.isEmpty) return;
    await db.transaction(() async {
      for (final entry in productIdToQty.entries) {
        await db.customUpdate(
          'UPDATE products SET stock = stock - ? WHERE id = ?',
          variables: [
            Variable.withReal(entry.value),
            Variable.withString(entry.key),
          ],
          updates: {db.products},
        );
      }
    });
  }

  /// Restock locally after a return where the cashier opted to add items back.
  Future<void> incrementLocalStock(Map<String, double> productIdToQty) async {
    if (productIdToQty.isEmpty) return;
    await db.transaction(() async {
      for (final entry in productIdToQty.entries) {
        await db.customUpdate(
          // Something made to order never left stock, so it does not go back.
          'UPDATE products SET stock = stock + ? WHERE id = ? AND track_stock <> 0',
          variables: [
            Variable.withReal(entry.value),
            Variable.withString(entry.key),
          ],
          updates: {db.products},
        );
      }
    });
  }

  // ───────────────────────── Mutations ─────────────────────────
  // All mutations are offline-first: write to local SQLite immediately, then
  // queue the server call (honored by SyncEngine via the queue's method).
  // Products with a `local-*` id only exist on the device until their create
  // syncs, so we skip server calls for them until a pull reconciles.

  bool _isServerSynced(String id) => !id.startsWith('local-');
  int get _now => DateTime.now().millisecondsSinceEpoch;

  /// Enqueue a server mutation with a fresh idempotency key so a retry after a
  /// lost response can be deduped by the backend.
  Future<void> _enqueue(String endpoint, String method, String bodyJson,
      {String? refKey, String? key}) {
    return db.enqueueSync(SyncQueueCompanion.insert(
      endpoint: endpoint,
      method: Value(method),
      bodyJson: bodyJson,
      refKey: Value(refKey),
      idempotencyKey: Value(key ?? _uuid.v4()),
      createdAt: _now,
    ));
  }

  /// Create a product. Online-first: a successful POST returns the canonical
  /// server row (real id). Offline/error: create a `local-*` row and queue the
  /// create so it lands on the server once connectivity returns.
  Future<Product> createProduct({
    required String name,
    required String sku,
    String? barcode,
    String? brand,
    required String categoryId,
    required double price,
    double? costPrice,
    double initialStock = 0,
    double? reorderPoint,
    String? description,
    String unitOfMeasure = 'unit',
    int? unitsPerBox,
    double? boxCost,
    List<String> imagePaths = const [],
  }) async {
    final body = <String, dynamic>{
      'name': name,
      'sku': sku,
      'barcode': ?barcode,
      'brand': ?brand,
      'categoryId': categoryId,
      'price': price,
      'costPrice': ?costPrice,
      'stock': initialStock,
      'reorderPoint': ?reorderPoint,
      'description': ?description,
      'unitOfMeasure': unitOfMeasure,
      'unitsPerCarton': ?unitsPerBox,
      'cartonPrice': ?boxCost,
    };

    Product local(String id) => Product(
          id: id,
          name: name,
          sku: sku,
          barcode: barcode,
          categoryId: categoryId,
          price: price,
          costPrice: costPrice,
          stock: initialStock,
          status: 'active',
          description: description ?? '',
          unitOfMeasure: unitOfMeasure,
          imageUrls: imagePaths,
          brand: brand,
          reorderPoint: reorderPoint,
          unitsPerBox: unitsPerBox,
          boxCost: boxCost,
        );

    // One key for this attempt and any replay of it: a create whose answer was
    // lost used to be sent again as a new product.
    final key = _uuid.v4();
    try {
      final res = await api.post('/products',
          body: body, headers: {'X-Idempotency-Key': key});
      final json = _firstObject(res);
      final created = json.isEmpty ? local('local-${_uuid.v4()}') : Product.fromJson(json);
      // Server-side JSON create can't carry the picked image files; keep the
      // local paths so the operator still sees their photos until next pull.
      final withImages = created.imageUrls.isEmpty && imagePaths.isNotEmpty
          ? created.copyWith(imageUrls: imagePaths)
          : created;
      await _upsertLocal(withImages);
      return withImages;
    } on ApiException catch (e) {
      // A refusal (the SKU is taken, the plan is full) is the answer. Saved
      // here anyway, it became a product only this till had, and its sales were
      // refused too.
      final status = e.statusCode;
      if (status != null && status < 500 && status != 408 && status != 429) rethrow;
      final product = local('local-${_uuid.v4()}');
      await _upsertLocal(product);
      // refKey lets the engine (a) hold back mutations queued against this
      // product until the create lands, and (b) adopt the server-assigned id.
      await _enqueue('/products', 'POST', jsonEncode(body),
          refKey: 'product:${product.id}', key: key);
      return product;
    }
  }

  /// Update an existing product. Local partial update + queued PUT.
  Future<void> updateProduct({
    required String productId,
    required String name,
    required String sku,
    String? barcode,
    String? brand,
    required double price,
    double? costPrice,
    double? reorderPoint,
    required String description,
    required String unitOfMeasure,
    Value<String?> categoryId = const Value.absent(),
    Value<int?> unitsPerBox = const Value.absent(),
    Value<double?> boxCost = const Value.absent(),
  }) async {
    // Null means "keep" to the server. Blank is sent only for what this edit
    // emptied, so a value added on another device since is not wiped.
    final had = await db.productById(productId);
    Object? cleared(Object? now, Object? before, Object blank) =>
        now == null && before != null ? blank : now;
    await db.updateProductRow(
      productId,
      ProductsCompanion(
        name: Value(name),
        sku: Value(sku),
        barcode: Value(barcode),
        brand: Value(brand),
        price: Value(price),
        costPrice: Value(costPrice),
        reorderPoint: Value(reorderPoint),
        description: Value(description),
        unitOfMeasure: Value(unitOfMeasure),
        categoryId: categoryId,
        unitsPerBox: unitsPerBox,
        boxCost: boxCost,
        updatedAt: Value(DateTime.now().toUtc().toIso8601String()),
      ),
    );
    // Queued for a `local-*` product too: the engine holds it until the create
    // has landed. It used to be dropped, and the next pull undid the edit.
    final body = <String, dynamic>{
      'name': name,
      'sku': sku,
      'barcode': cleared(barcode, had?.barcode, ''),
      'brand': cleared(brand, had?.brand, ''),
      'price': price,
      'costPrice': costPrice,
      'reorderPoint': cleared(reorderPoint, had?.reorderPoint, ''),
      'description': description,
      'unitOfMeasure': unitOfMeasure,
      if (categoryId.present) 'categoryId': categoryId.value ?? '',
      if (unitsPerBox.present) 'unitsPerCarton': unitsPerBox.value,
      // The server keeps the old one when it is sent null; 0 clears it.
      if (boxCost.present) 'cartonPrice': boxCost.value ?? 0,
    };
    await _enqueue('/products/$productId', 'PUT', jsonEncode(body));
  }

  /// Change only the price, the cost or how it is bought. Sent as just those
  /// fields, so it cannot put back a name or a barcode edited elsewhere.
  Future<void> updateMoney(
    String productId, {
    double? price,
    double? costPrice,
    int? unitsPerBox,
    double? boxCost,
  }) async {
    await db.updateProductRow(
      productId,
      ProductsCompanion(
        price: Value.absentIfNull(price),
        costPrice: Value.absentIfNull(costPrice),
        unitsPerBox: Value.absentIfNull(unitsPerBox),
        boxCost: Value.absentIfNull(boxCost),
        updatedAt: Value(DateTime.now().toUtc().toIso8601String()),
      ),
    );
    // Queued for a `local-*` product too: the engine holds it until the create
    // has landed.
    await _enqueue(
      '/products/$productId',
      'PUT',
      jsonEncode({
        'price': ?price,
        'costPrice': ?costPrice,
        'unitsPerCarton': ?unitsPerBox,
        'cartonPrice': ?boxCost,
      }),
    );
  }

  /// Archive / restore a product (soft delete).
  Future<void> setArchived({required String productId, required bool archived}) async {
    final status = archived ? 'archived' : 'active';
    await db.updateProductRow(productId, ProductsCompanion(status: Value(status)));
    if (_isServerSynced(productId)) {
      await _enqueue(
        '/products/$productId/archive',
        'PATCH',
        jsonEncode({'targetStatus': status}),
      );
    }
  }

  /// Permanently delete a product.
  Future<void> deleteProduct(String productId) async {
    await db.deleteProductById(productId);
    if (_isServerSynced(productId)) {
      await _enqueue('/products/$productId', 'DELETE', '');
    }
  }

  /// Set a product's stock to what was counted, logging the movement. For
  /// counts only: anything else goes through [moveStock].
  Future<void> adjustStock({
    required String productId,
    required double newAbsoluteStock,
    required String reason,
  }) async {
    final row = await db.productById(productId);
    final prev = row?.stock ?? 0;
    await db.updateProductRow(productId, ProductsCompanion(stock: Value(newAbsoluteStock)));
    await _logMovement(
      productId: productId,
      productName: row?.name ?? productId,
      previous: prev,
      next: newAbsoluteStock,
      reason: reason,
    );
    // Queued even for a `local-*` product: the engine holds the entry until the
    // product's create lands, then rewrites the endpoint to the server id.
    await _enqueue(
      '/products/$productId/stock',
      'PATCH',
      jsonEncode({'newQuantity': newAbsoluteStock, 'reason': reason, 'mode': 'absolute'}),
    );
  }

  /// Stock that came in ([change] above zero) or went out. Sent as the amount
  /// that moved, not a new total: a total worked out here would undo sales
  /// another till made in the meantime, and the books would record the wrong
  /// size of delivery or loss. The queue's idempotency key keeps a retry from
  /// moving it twice.
  Future<void> moveStock({
    required String productId,
    required double change,
    required String reason,
    String? note,
  }) async {
    final row = await db.productById(productId);
    final previous = row?.stock ?? 0;
    // The server stops at none left, so this does too.
    final next = previous + change < 0 ? 0.0 : previous + change;
    await db.updateProductRow(productId, ProductsCompanion(stock: Value(next)));
    final delivery = reason == receivingStockReason;
    await _logMovement(
      productId: productId,
      productName: row?.name ?? productId,
      previous: previous,
      next: next,
      reason: !delivery
          ? reason
          : (note == null || note.isEmpty)
              ? 'Received stock'
              : 'Received: $note',
    );
    await _enqueue(
      '/products/$productId/stock',
      'PATCH',
      jsonEncode({'newQuantity': change, 'reason': reason, 'mode': 'delta'}),
    );
  }

  Future<void> _logMovement({
    required String productId,
    required String productName,
    required double previous,
    required double next,
    required String reason,
  }) async {
    await db.insertStockMovement(StockMovementsCompanion.insert(
      productId: productId,
      productName: productName,
      delta: next - previous,
      previousStock: previous,
      newStock: next,
      reason: reason,
      createdAt: _now,
      synced: const Value(1),
    ));
  }

  Future<void> _upsertLocal(Product p) => db.upsertProducts([
        ProductsCompanion.insert(
          id: p.id,
          name: p.name,
          sku: p.sku,
          barcode: Value(p.barcode),
          categoryId: Value(p.categoryId),
          price: p.price,
          costPrice: Value(p.costPrice),
          stock: p.stock,
          status: Value(p.status),
          description: Value(p.description),
          unitOfMeasure: Value(p.unitOfMeasure),
          imageUrlsJson: Value(jsonEncode(p.imageUrls)),
          brand: Value(p.brand),
          reorderPoint: Value(p.reorderPoint),
          unitsPerBox: Value(p.unitsPerBox),
          boxCost: Value(p.boxCost),
          trackStock: Value(p.trackStock),
        taxClass: Value(p.taxClass),
        itemKind: Value(p.itemKind),
        wholesalePrice: Value(p.wholesalePrice),
        priceTiersJson: Value(jsonEncode(p.priceTiers)),
        sellPacksJson: Value(jsonEncode(p.sellPacks)),
        variantGroupId: Value(p.variantGroupId),
        ),
      ]);

  static Map<String, dynamic> _firstObject(dynamic res) {
    if (res is Map && res['data'] is Map) {
      return Map<String, dynamic>.from(res['data'] as Map);
    }
    if (res is Map && res['product'] is Map) {
      return Map<String, dynamic>.from(res['product'] as Map);
    }
    if (res is Map) return Map<String, dynamic>.from(res);
    return const {};
  }

  static Product _toModel(ProductRow row) => Product(
        id: row.id,
        name: row.name,
        sku: row.sku,
        barcode: row.barcode,
        categoryId: row.categoryId,
        price: row.price,
        costPrice: row.costPrice,
        stock: row.stock,
        status: row.status,
        description: row.description,
        unitOfMeasure: row.unitOfMeasure,
        imageUrls: _decodeStringList(row.imageUrlsJson),
        brand: row.brand,
        reorderPoint: row.reorderPoint,
        unitsPerBox: row.unitsPerBox,
        boxCost: row.boxCost,
        trackStock: row.trackStock,
        taxClass: row.taxClass,
        itemKind: row.itemKind,
        updatedAt: row.updatedAt,
        wholesalePrice: row.wholesalePrice,
        priceTiers: Product.jsonRows(row.priceTiersJson),
        sellPacks: Product.jsonRows(row.sellPacksJson),
        variantGroupId: row.variantGroupId,
      );

  static List<String> _decodeStringList(String json) {
    try {
      final v = jsonDecode(json);
      if (v is List) return v.map((e) => e.toString()).toList();
    } catch (_) {}
    return const [];
  }
}

/// Extracts the product array from any of the response shapes the API uses.
/// Refuses to interpret an unrecognized payload as an empty collection: a pull
/// reconciles deletions, so "I didn't understand the response" must never be
/// mistaken for "the store has no products".
List _requireList(dynamic res) {
  if (res is List) return res;
  if (res is Map && res['data'] is List) return res['data'] as List;
  if (res is Map && res['products'] is List) return res['products'] as List;
  throw ApiException(null, 'Unexpected response shape from the server');
}
