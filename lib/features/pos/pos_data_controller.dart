import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../core/logger.dart';
import '../auth/auth_controller.dart';
import '../../data/models/category.dart';
import '../../data/models/customer.dart';
import '../../data/models/product.dart';
import '../../data/models/store_settings.dart';

/// How stale the catalog may get before a background refresh is triggered.
const _refreshInterval = Duration(minutes: 5);

class PosDataState {
  const PosDataState({
    this.loading = true,
    this.refreshing = false,
    this.error,
    this.products = const [],
    this.customers = const [],
    this.categories = const [],
    this.settings,
    this.lastUpdated,
  });

  /// First load only — the screen has nothing to show yet.
  final bool loading;

  /// A refresh is running behind data that is already on screen. The POS keeps
  /// trading through it; nothing blocks and nothing is blanked out.
  final bool refreshing;

  /// Set when the last refresh failed. Cached data is still shown — this is a
  /// "couldn't reach the server" note, not an empty state.
  final String? error;

  final List<Product> products;
  final List<Customer> customers;

  /// Doubles as a restaurant's MENU SECTIONS, which is why the till needs them
  /// — the section tabs above the product grid are these, in their own order.
  final List<Category> categories;
  final StoreSettings? settings;

  /// When the catalog last came back from the server.
  final DateTime? lastUpdated;

  PosDataState copyWith({
    bool? loading,
    bool? refreshing,
    String? error,
    bool clearError = false,
    List<Product>? products,
    List<Customer>? customers,
    List<Category>? categories,
    StoreSettings? settings,
    DateTime? lastUpdated,
  }) {
    return PosDataState(
      loading: loading ?? this.loading,
      refreshing: refreshing ?? this.refreshing,
      error: clearError ? null : (error ?? this.error),
      products: products ?? this.products,
      customers: customers ?? this.customers,
      categories: categories ?? this.categories,
      settings: settings ?? this.settings,
      lastUpdated: lastUpdated ?? this.lastUpdated,
    );
  }
}

/// Owns the POS's view of server data.
///
/// Local SQLite is the read path — the screens are driven by Drift streams and
/// render the instant the app opens, offline or not. Server pulls only top that
/// cache up, so a slow or missing network changes how *fresh* the data is, never
/// whether the till works.
class PosDataController extends StateNotifier<PosDataState> {
  PosDataController(this.ref) : super(const PosDataState());

  final Ref ref;

  final _subs = <StreamSubscription<void>>[];
  Timer? _refreshTimer;
  bool _watching = false;

  /// Whether we are already following the active store.
  bool _storeBound = false;

  /// The store the current subscriptions belong to, so a change can be told
  /// apart from a rebuild that landed on the same store.
  String? _storeId;

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> initialize() async {
    _followActiveStore();
    _watchLocal();

    // Cached settings first so currency/tax render correctly before any
    // network call resolves.
    final settingsRepo = ref.read(settingsRepositoryProvider);
    final cached = await settingsRepo.load();
    final lastPull = await ref.read(productsRepositoryProvider).lastCatalogPull();
    state = state.copyWith(
      loading: false,
      settings: cached,
      lastUpdated: lastPull,
    );

    await refresh();

    // Keep the catalog current while the till sits idle, so a price change made
    // on the web doesn't wait for someone to hit refresh.
    _refreshTimer ??= Timer.periodic(_refreshInterval, (_) => refresh());
  }

  /// Re-point the local streams when the active store changes.
  ///
  /// `appDatabaseProvider` is scoped to the signed-in store: the session
  /// restoring at startup, and every later store switch, closes that database
  /// and opens a different file, rebuilding each repository under it. Our
  /// subscriptions are taken with `ref.read` and then latched by [_watching],
  /// so without this they keep pointing at the OLD database — which is closed
  /// from under them and simply stops emitting. The till is left showing
  /// whatever that file held: the catalog of the store just switched away from,
  /// or nothing at all when the streams were bound before sign-in resolved and
  /// the database was still the signed-out scratch file. That last case is the
  /// one that reads as "the till has no products while the inventory list has
  /// them all" — the inventory list watches the provider, so it re-subscribes
  /// by itself, and only the till was left behind.
  void _followActiveStore() {
    if (_storeBound) return;
    _storeBound = true;
    _storeId = ref.read(authStateProvider).session?.user.currentStoreId;
    ref.listen<String?>(
      authStateProvider.select((s) => s.session?.user.currentStoreId),
      (_, next) {
        if (next == _storeId) return;
        _storeId = next;
        _rebindLocal();
        unawaited(refresh());
      },
    );
  }

  /// Drop the streams and the data they produced, then subscribe again — this
  /// time against the incoming store's database.
  void _rebindLocal() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _watching = false;
    // Two things matter here. The previous store's catalog must not linger on
    // screen under the new store's name, even for the instant before the first
    // stream event arrives. And `refreshing` is cleared so the pull queued
    // right after this is not swallowed by the in-flight guard belonging to the
    // store we just left.
    state = state.copyWith(
      products: const [],
      customers: const [],
      categories: const [],
      refreshing: false,
    );
    _watchLocal();
  }

  /// Subscribe to the local database once; every later write (a sale, a sync
  /// pull, an edit) flows to the UI through these streams.
  void _watchLocal() {
    if (_watching) return;
    _watching = true;
    _subs.add(ref.read(productsRepositoryProvider).watchActive().listen(
          (products) => state = state.copyWith(products: products, loading: false),
        ));
    _subs.add(ref.read(customersRepositoryProvider).watchAll().listen(
          (customers) => state = state.copyWith(customers: customers),
        ));
    _subs.add(ref.read(categoriesRepositoryProvider).watchAll().listen(
          (categories) => state = state.copyWith(categories: categories),
        ));
  }

  /// Pull everything the POS needs, in parallel, without blocking the screen.
  ///
  /// Each source is independent: a failing customers endpoint must not cost us
  /// the catalog, and a failing catalog must not cost us the store settings.
  /// The error line is only set if *nothing* got through.
  Future<void> refresh() async {
    if (state.refreshing) return;
    _watchLocal();
    state = state.copyWith(refreshing: true, clearError: true);

    final products = ref.read(productsRepositoryProvider);
    final customers = ref.read(customersRepositoryProvider);
    final categories = ref.read(categoriesRepositoryProvider);
    final settingsRepo = ref.read(settingsRepositoryProvider);

    // Push local writes first: the pull skips products with queued changes, so
    // draining first is what lets the server's copy win again.
    try {
      await ref.read(syncEngineProvider).drain();
    } catch (e) {
      log.d('Pre-refresh drain failed (continuing): $e');
    }

    StoreSettings? settings;
    final failures = <String>[];
    var succeeded = 0;

    Future<void> pull(String label, Future<void> Function() run) async {
      try {
        await run();
        succeeded++;
      } catch (e) {
        failures.add(label);
        log.w('Refresh failed for $label: $e');
      }
    }

    await Future.wait([
      pull('catalog', products.pullFromServer),
      pull('customers', customers.pullFromServer),
      pull('categories', categories.pullFromServer),
      pull('settings', () async => settings = await settingsRepo.pullFromServer()),
    ]);

    state = state.copyWith(
      loading: false,
      refreshing: false,
      settings: settings ?? state.settings,
      lastUpdated: succeeded > 0 ? DateTime.now() : state.lastUpdated,
      error: failures.isEmpty
          ? null
          : succeeded == 0
              ? 'Working offline — showing saved data'
              : 'Some data could not be refreshed (${failures.join(', ')})',
      clearError: failures.isEmpty,
    );
  }
}

final StateNotifierProvider<PosDataController, PosDataState> posDataProvider =
    StateNotifierProvider<PosDataController, PosDataState>((ref) {
  return PosDataController(ref);
});
