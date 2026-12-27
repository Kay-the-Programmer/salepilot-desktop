import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app_providers.dart';
import '../../../core/reorder.dart';
import '../../../core/stock/product_checks.dart';
import '../../../data/api/api_client.dart';
import '../../../data/db/app_database.dart';
import '../../../data/models/product.dart';
import '../../../data/models/store_settings.dart';
import '../../../data/repositories/products_repository.dart';
import '../../../shared/currency.dart';
import '../../auth/auth_controller.dart';
import '../../pos/pos_data_controller.dart';
import 'stock_desk.dart';

CheckItem checkItemOf(Product p, {double storeThreshold = 0}) => CheckItem(
      id: p.id,
      name: p.name,
      sku: p.sku,
      barcode: p.barcode ?? '',
      price: p.price,
      cost: p.costPrice ?? 0,
      stock: p.stock,
      kg: p.isWeighed,
      kind: ItemKind.of(p.itemKind, trackStock: p.trackStock),
      archived: !p.isActive,
      variantGroupId: p.variantGroupId,
      perCrate: (p.unitsPerBox ?? 0).toDouble(),
      cratePrice: p.boxCost ?? 0,
      categoryId: p.categoryId,
      threshold: thresholdFor(p.reorderPoint, storeThreshold),
    );

/// Every product as the checks see it, archived included.
final checkItemsProvider = StreamProvider<List<CheckItem>>((ref) {
  final threshold = ref.watch(posDataProvider.select((s) => s.settings?.lowStockThreshold)) ?? 0;
  return ref.watch(productsRepositoryProvider).watchAll().map(
        (all) => [for (final p in all) checkItemOf(p, storeThreshold: threshold.toDouble())],
      );
});

/// Problems somebody has said are right, and ones left for later. Kept in this
/// shop's own database on this till.
class IssueMarks extends StateNotifier<({Set<String> ok, Set<String> skipped})> {
  IssueMarks(this._ref) : super((ok: const {}, skipped: const {})) {
    _load();
  }

  final Ref _ref;
  static const _okKey = 'stock:ok-issues', _skippedKey = 'stock:skipped-issues';

  Future<void> _load() async {
    final db = _ref.read(appDatabaseProvider);
    Future<Set<String>> read(String key) async {
      try {
        return (jsonDecode(await db.getSetting(key) ?? '[]') as List).cast<String>().toSet();
      } catch (_) {
        return {};
      }
    }

    final ok = await read(_okKey), skipped = await read(_skippedKey);
    if (mounted) state = (ok: {...ok, ...state.ok}, skipped: {...skipped, ...state.skipped});
  }

  void accept(Iterable<String> keys) {
    if (keys.isEmpty) return;
    state = (ok: _add(_okKey, state.ok, keys), skipped: state.skipped);
  }

  void skip(String key) =>
      state = (ok: state.ok, skipped: _add(_skippedKey, state.skipped, [key]));

  Set<String> _add(String name, Set<String> to, Iterable<String> keys) {
    final all = [...to.where((k) => !keys.contains(k)), ...keys];
    // Old answers are about figures long since changed.
    final kept = all.skip(all.length > 500 ? all.length - 500 : 0).toSet();
    _ref.read(appDatabaseProvider).setSetting(name, jsonEncode(kept.toList()));
    return kept;
  }
}

final issueMarksProvider =
    StateNotifierProvider<IssueMarks, ({Set<String> ok, Set<String> skipped})>((ref) {
  ref.watch(appDatabaseProvider);
  return IssueMarks(ref);
});

/// What is wrong with the catalogue. Judged on every product, not the listed
/// ones: a problem does not go away because of a search. Nothing for staff,
/// who cannot fix any of it.
final productIssuesProvider = Provider<Map<String, ProductIssue>>((ref) {
  final manages = ref.watch(
    authStateProvider.select((s) => s.session?.user.canManageInventory ?? false),
  );
  if (!manages) return const {};
  return productIssues(
    ref.watch(checkItemsProvider).valueOrNull ?? const [],
    ref.watch(stockDeskProvider).money,
    ref.watch(issueMarksProvider.select((m) => m.ok)),
  );
});

final stockDeskProvider = Provider<TillStockDesk>(TillStockDesk.new);

/// Saves the till's way: into its own database first, then to the server.
class TillStockDesk implements StockDesk {
  TillStockDesk(this._ref);
  final Ref _ref;

  StoreSettings get _settings => _ref.read(posDataProvider).settings ?? StoreSettings();

  @override
  String money(num amount) => formatCurrency(amount.toDouble(), _settings);

  @override
  String get currencySymbol => _settings.currencySymbol;

  @override
  List<CheckItem> get items => _ref.read(checkItemsProvider).valueOrNull ?? const [];

  @override
  Set<String> get okIssues => _ref.read(issueMarksProvider).ok;

  @override
  Set<String> get skippedIssues => _ref.read(issueMarksProvider).skipped;

  @override
  void accept(Iterable<String> keys) => _ref.read(issueMarksProvider.notifier).accept(keys);

  @override
  void skip(String key) => _ref.read(issueMarksProvider.notifier).skip(key);

  bool get _online => _ref.read(syncEngineProvider).current.online;

  /// Sends what is waiting. True when a change to this product is still only
  /// on this till afterwards.
  Future<bool> send(String productId) async {
    final engine = _ref.read(syncEngineProvider), db = _ref.read(appDatabaseProvider);
    for (var tries = 0; tries < 4; tries++) {
      try {
        await engine.drain().timeout(const Duration(seconds: 8));
      } catch (_) {
        // It stays in the queue and goes later.
      }
      if (!(await db.pendingMutatedProductIds()).contains(productId)) return false;
      if (!_online) return true;
      // Another send was already running and may not have reached this one.
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return true;
  }

  /// Makes one change here and sends it. When the server refuses it, it is
  /// undone here and said, not shown as saved.
  Future<bool> _change(String productId, Future<void> Function(ProductsRepository) make) async {
    final db = _ref.read(appDatabaseProvider);
    final last = await db.lastSyncEntryId();
    final before = await db.productById(productId);
    await make(_ref.read(productsRepositoryProvider));
    final after = await db.productById(productId);
    final offline = await send(productId);
    final refused = await db.refusedProductEntries(productId, after: last);
    if (refused.isEmpty) return offline;
    for (final entry in refused) {
      await db.deleteSyncEntry(entry.id);
    }
    final now = await db.productById(productId);
    if (before != null && after != null && now != null) {
      await db.updateProductRow(
        productId,
        ProductsCompanion(
          price: Value(before.price),
          costPrice: Value(before.costPrice),
          unitsPerBox: Value(before.unitsPerBox),
          boxCost: Value(before.boxCost),
          status: Value(before.status),
          // Whatever sold meanwhile stays sold.
          stock: Value(now.stock + before.stock - after.stock),
        ),
      );
    }
    final why = (refused.first.lastError ?? '').replaceFirst(RegExp(r'^HTTP \d+: '), '');
    throw DeskException(why.isEmpty ? 'The shop refused this change.' : why);
  }

  @override
  Future<bool> save(CheckItem item, MoneyPatch patch) => _change(
        item.id,
        (repo) => repo.updateMoney(
          item.id,
          price: patch.price,
          costPrice: patch.cost,
          unitsPerBox: patch.perCrate,
          boxCost: patch.cratePrice,
        ),
      );

  @override
  Future<bool> move(CheckItem item, double change, String reason, {String? note}) => _change(
        item.id,
        (repo) => repo.moveStock(productId: item.id, change: change, reason: reason, note: note),
      );

  @override
  Future<bool> count(CheckItem item, double counted) => _change(
        item.id,
        (repo) =>
            repo.adjustStock(productId: item.id, newAbsoluteStock: counted, reason: reasonCount),
      );

  @override
  Future<void> merge(CheckItem keep, CheckItem drop, double? counted) async {
    if (!_online) {
      throw const DeskException('This needs a connection. Try again when you are back online.');
    }
    if (counted != null) {
      await count(keep, counted);
      if (drop.stock != 0) await count(drop, 0);
    }
    // Last, so a half-finished merge never hides stock that was not moved.
    await _change(drop.id, (repo) => repo.setArchived(productId: drop.id, archived: true));
  }

  /// What the server said, or that it could not be reached.
  Future<T> _ask<T>(Future<T> Function(ApiClient api) call) async {
    try {
      return await call(_ref.read(apiClientProvider));
    } on ApiException catch (e) {
      throw DeskException(
        e.statusCode == null
            ? 'No connection, so nothing was saved. Try again when you are back online.'
            : e.message,
      );
    }
  }

  @override
  Future<List<OpenOrder>> openOrders(String productId) =>
      _ask((api) async => OpenOrder.listFor(await api.get('/purchase-orders'), productId));

  @override
  Future<void> receiveOrder(OpenOrder order, CheckItem item, double quantity) async {
    await _ask(
      (api) => api.post('/purchase-orders/${order.id}/receive', body: [
        {'productId': item.id, 'quantity': quantity},
      ]),
    );
    // The server moved the stock and worked out the new cost.
    try {
      await _ref.read(productsRepositoryProvider).pullFromServer();
    } catch (_) {
      // It is received; the figures here catch up at the next refresh.
    }
  }

  @override
  Future<SuggestedPrice?> priceForCost(double cost, String? categoryId) => _ask(
        (api) async => SuggestedPrice.fromJson(
          await api.get('/automation/price-for-cost', query: {
            'cost': cost,
            'categoryId': ?categoryId,
          }),
        ),
      );

  @override
  Future<PastCosts> pastCosts(String productId) => _ask(
        (api) async => PastCosts.fromJson(
          Map<String, dynamic>.from(await api.get('/products/$productId/past-costs') as Map),
        ),
      );

  @override
  Future<void> fixPastCosts(String productId, List<double> costs, double cost) => _ask(
        (api) => api.post('/products/$productId/past-costs', body: {'costs': costs, 'cost': cost}),
      );

  @override
  bool get takesNotes => true;

  /// The lists here follow the till's own database, so they already have it.
  @override
  void refresh() {}
}
