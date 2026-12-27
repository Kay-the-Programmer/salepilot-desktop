import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../core/reorder.dart';
import '../pos/pos_data_controller.dart';
import '../../data/models/product.dart';
import 'checks/till_stock_desk.dart';

enum StockFilter {
  all,
  lowStock,
  outOfStock,
  inStock,
  archived,

  /// Only what has a mistake in it. Reached from the panel that counts them.
  needsLook,
}

class InventoryState {
  const InventoryState({
    this.query = '',
    this.filter = StockFilter.all,
  });

  final String query;
  final StockFilter filter;

  InventoryState copyWith({String? query, StockFilter? filter}) =>
      InventoryState(
        query: query ?? this.query,
        filter: filter ?? this.filter,
      );
}

class InventoryController extends StateNotifier<InventoryState> {
  InventoryController() : super(const InventoryState());

  void setQuery(String q) => state = state.copyWith(query: q);
  void setFilter(StockFilter f) => state = state.copyWith(filter: f);
  void clear() => state = const InventoryState();
}

final inventoryControllerProvider =
    StateNotifierProvider<InventoryController, InventoryState>(
        (ref) => InventoryController());

/// Pulls products from the local DB (offline-first), then applies the
/// current search query + stock filter. Reactive — re-emits whenever the
/// underlying product list, query, or filter changes.
final filteredInventoryProvider = StreamProvider<List<Product>>((ref) {
  final repo = ref.watch(productsRepositoryProvider);
  final filter = ref.watch(inventoryControllerProvider.select((s) => s.filter));
  final query = ref.watch(inventoryControllerProvider.select((s) => s.query));
  // The shop's low-stock default. A product with no reorder point of its own
  // is judged against this, which is what the server does — see core/reorder.
  final storeThreshold =
      ref.watch(posDataProvider).settings?.lowStockThreshold ?? 0;

  final issues = filter == StockFilter.needsLook ? ref.watch(productIssuesProvider) : null;

  // Use watchAll so archived products can be surfaced in their own filter.
  return repo.watchAll().map((products) {
    final q = query.trim().toLowerCase();
    return products.where((p) {
      // Status axis: archived filter shows ONLY archived; all other filters
      // show ONLY active products.
      if (filter == StockFilter.archived) {
        if (p.isActive) return false;
      } else {
        if (!p.isActive) return false;
      }
      if (issues != null && !issues.containsKey(p.id)) return false;
      // Stock filter (only applies to active products). Something made to
      // order has no stock to run out of, so it is never low or out — the
      // rule the web's Stock page follows.
      if (filter == StockFilter.outOfStock && (p.stock > 0 || !p.trackStock)) return false;
      if (filter == StockFilter.lowStock) {
        // out-of-stock is its own bucket
        if (p.stock <= 0 || !p.trackStock) return false;
        if (!isLow(
          stock: p.stock,
          reorderPoint: p.reorderPoint,
          storeThreshold: storeThreshold,
        )) {
          return false;
        }
      }
      if (filter == StockFilter.inStock && p.stock <= 0 && p.trackStock) return false;
      // Search filter
      if (q.isNotEmpty) {
        final hit = p.name.toLowerCase().contains(q) ||
            p.sku.toLowerCase().contains(q) ||
            (p.barcode ?? '').toLowerCase().contains(q) ||
            (p.brand ?? '').toLowerCase().contains(q);
        if (!hit) return false;
      }
      return true;
    }).toList();
  });
});

/// Top-of-screen stats for the inventory dashboard.
class InventoryStats {
  const InventoryStats({
    required this.total,
    required this.lowStock,
    required this.outOfStock,
    required this.totalStockValue,
    required this.totalRetailValue,
  });
  final int total;
  final int lowStock;
  final int outOfStock;

  /// Stock at cost — what the books carry the inventory at.
  final double totalStockValue;

  /// Stock at selling price — what it brings in if it all sells.
  final double totalRetailValue;
}

final inventoryStatsProvider = StreamProvider<InventoryStats>((ref) {
  final repo = ref.watch(productsRepositoryProvider);
  final storeThreshold =
      ref.watch(posDataProvider).settings?.lowStockThreshold ?? 0;
  return repo.watchActive().map((products) {
    int low = 0;
    int out = 0;
    double value = 0;
    double retail = 0;
    for (final p in products) {
      if (!p.trackStock) continue;
      if (p.stock <= 0) {
        out++;
      } else if (isLow(
        stock: p.stock,
        reorderPoint: p.reorderPoint,
        storeThreshold: storeThreshold,
      )) {
        low++;
      }
      // Stock at COST, matching dashboard_controller and the server's
      // `SUM(stock * cost_price)`. Falling back to the retail price valued
      // stock at what it might sell for, so this card disagreed with the
      // dashboard on the next screen over.
      value += (p.costPrice ?? 0) * p.stock;
      retail += p.price * p.stock;
    }
    return InventoryStats(
      total: products.length,
      lowStock: low,
      outOfStock: out,
      totalStockValue: value,
      totalRetailValue: retail,
    );
  });
});

/// Pending stock-adjustment count from the local sync queue.
/// Used to show "N adjustments waiting to sync" hints in the UI.
final pendingStockAdjustmentsProvider = StreamProvider<int>((ref) {
  final db = ref.watch(appDatabaseProvider);
  // Poll every 3 seconds — sync queue doesn't expose a stream natively but
  // changes infrequently enough that polling is fine.
  return Stream.periodic(const Duration(seconds: 3), (_) => null)
      .asyncMap((_) async {
    final all = await db.dueSyncEntries(now: 1 << 62, limit: 1000);
    return all.where((e) => e.endpoint.startsWith('/products/')).length;
  });
});

/// Product mutations parked in the dead-letter — adjustments the operator
/// believes are saved but that the server never accepted. These are invisible
/// to [pendingStockAdjustmentsProvider] (which only counts live entries), so
/// the Inventory bar shows them separately with a retry action.
final failedStockAdjustmentsProvider = StreamProvider<int>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return Stream.periodic(const Duration(seconds: 3), (_) => null)
      .asyncMap((_) => db.failedProductMutationCount());
});
