import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/receipt_printer.dart';
import 'data/db/app_database.dart';
import 'data/repositories/categories_repository.dart';
import 'data/repositories/customers_repository.dart';
import 'data/repositories/expenses_repository.dart';
import 'data/repositories/products_repository.dart';
import 'data/repositories/qr_orders_repository.dart';
import 'data/repositories/returns_repository.dart';
import 'data/repositories/sales_repository.dart';
import 'data/repositories/settings_repository.dart';
import 'data/repositories/stock_take_repository.dart';
import 'data/repositories/tabs_repository.dart';
import 'data/services/ai_service.dart';
import 'data/services/usage_beacon.dart';
import 'data/services/zra_bridge.dart';
import 'data/services/zra_receipt.dart';
import 'data/sync/sync_engine.dart';
import 'features/auth/auth_controller.dart';

/// The local cache, scoped to the signed-in store.
///
/// None of the cached tables carry a store id, so the file itself is the tenant
/// boundary. Watching the active store means a switch tears this database down
/// and opens the incoming store's own file, rebuilding every repository below
/// with it — without this, a till that had signed into two stores showed the
/// first store's customers and open invoices to the second.
final Provider<AppDatabase> appDatabaseProvider = Provider<AppDatabase>((ref) {
  final storeId = ref.watch(
    authStateProvider.select((s) => s.session?.user.currentStoreId),
  );
  final db = AppDatabase(storeId: storeId);
  ref.onDispose(db.close);
  return db;
});

/// Who is signed in, for filing a saved list's version under. Asked at the time
/// of each pull: a second person can sign in to the same shop, or have their
/// role changed, without the database or the repositories being rebuilt.
final Provider<String? Function()> viewerProvider =
    Provider<String? Function()>((ref) {
      return () {
        final user = ref.read(authStateProvider).session?.user;
        return user == null || user.id.isEmpty ? null : '${user.id}|${user.role}';
      };
    });

final Provider<ProductsRepository> productsRepositoryProvider =
    Provider<ProductsRepository>((ref) {
      return ProductsRepository(
        api: ref.watch(apiClientProvider),
        db: ref.watch(appDatabaseProvider),
        viewer: ref.watch(viewerProvider),
      );
    });

final Provider<ExpensesRepository> expensesRepositoryProvider =
    Provider<ExpensesRepository>((ref) {
      return ExpensesRepository(
        api: ref.watch(apiClientProvider),
        db: ref.watch(appDatabaseProvider),
      );
    });

final Provider<CustomersRepository> customersRepositoryProvider =
    Provider<CustomersRepository>((ref) {
      return CustomersRepository(
        api: ref.watch(apiClientProvider),
        db: ref.watch(appDatabaseProvider),
        viewer: ref.watch(viewerProvider),
      );
    });

final Provider<CategoriesRepository> categoriesRepositoryProvider =
    Provider<CategoriesRepository>((ref) {
      return CategoriesRepository(
        api: ref.watch(apiClientProvider),
        db: ref.watch(appDatabaseProvider),
        viewer: ref.watch(viewerProvider),
      );
    });

final Provider<AiService> aiServiceProvider = Provider<AiService>((ref) {
  return AiService(api: ref.watch(apiClientProvider));
});

final Provider<UsageBeacon> usageBeaconProvider = Provider<UsageBeacon>((ref) {
  return UsageBeacon(api: ref.watch(apiClientProvider));
});

final Provider<StockTakeRepository> stockTakeRepositoryProvider =
    Provider<StockTakeRepository>((ref) {
      return StockTakeRepository(
        db: ref.watch(appDatabaseProvider),
        products: ref.watch(productsRepositoryProvider),
      );
    });

/// Open bills (restaurants, bars, cafes).
///
/// No database here on purpose: a bill is shared between the tills on the
/// floor, so it is read from and written to the server directly rather than
/// cached and queued. See TabsRepository for why.
final Provider<TabsRepository> tabsRepositoryProvider =
    Provider<TabsRepository>((ref) {
      return TabsRepository(api: ref.watch(apiClientProvider));
    });

/// Orders customers send in by scanning the code on their table, and the
/// codes, offers and members behind them. No database here either: an order
/// belongs to the floor, so it is read from and written to the server
/// directly. See QrOrdersRepository.
final Provider<QrOrdersRepository> qrOrdersRepositoryProvider =
    Provider<QrOrdersRepository>((ref) {
      return QrOrdersRepository(api: ref.watch(apiClientProvider));
    });

final Provider<SettingsRepository> settingsRepositoryProvider =
    Provider<SettingsRepository>((ref) {
      return SettingsRepository(
        api: ref.watch(apiClientProvider),
        db: ref.watch(appDatabaseProvider),
        viewer: ref.watch(viewerProvider),
      );
    });

final Provider<SalesRepository> salesRepositoryProvider =
    Provider<SalesRepository>((ref) {
      return SalesRepository(
        api: ref.watch(apiClientProvider),
        db: ref.watch(appDatabaseProvider),
        products: ref.watch(productsRepositoryProvider),
      );
    });

final Provider<ReturnsRepository> returnsRepositoryProvider =
    Provider<ReturnsRepository>((ref) {
      return ReturnsRepository(
        api: ref.watch(apiClientProvider),
        db: ref.watch(appDatabaseProvider),
        products: ref.watch(productsRepositoryProvider),
      );
    });

final Provider<SyncEngine> syncEngineProvider = Provider<SyncEngine>((ref) {
  final engine = SyncEngine(
    db: ref.watch(appDatabaseProvider),
    sales: ref.watch(salesRepositoryProvider),
  );
  ref.onDispose(engine.dispose);
  return engine;
});

/// The till's end of ZRA Smart Invoice.
///
/// Watches the active store because the VSDC belongs to one taxpayer: a store
/// switch must tear the poller down and build the incoming shop's own, or a
/// filing would be posted to a device registered to somebody else's TPIN.
final Provider<ZraBridge> zraBridgeProvider = Provider<ZraBridge>((ref) {
  final storeId = ref.watch(
    authStateProvider.select((s) => s.session?.user.currentStoreId),
  );
  final bridge = ZraBridge(
    api: ref.watch(apiClientProvider),
    prefs: ref.watch(appPrefsProvider),
    storeId: storeId,
  );
  ref.onDispose(bridge.dispose);
  return bridge;
});

final StreamProvider<ZraStatus> zraStatusProvider =
    StreamProvider<ZraStatus>((ref) {
      return ref.watch(zraBridgeProvider).status;
    });

/// The counter's receipt printer. Per-machine, so it reads the local prefs
/// rather than anything store-scoped.
final Provider<ReceiptPrinter> receiptPrinterProvider = Provider<ReceiptPrinter>((ref) {
  final api = ref.watch(apiClientProvider);
  return ReceiptPrinter(
    ref.watch(appPrefsProvider),
    zraLookup: (saleId) => fetchZraReceipt(api, saleId),
  );
});

final StreamProvider<SyncStatus> syncStatusProvider =
    StreamProvider<SyncStatus>((ref) {
      final engine = ref.watch(syncEngineProvider);
      return engine.status;
    });
