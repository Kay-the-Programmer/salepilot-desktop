import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import '../../data/repositories/sales_repository.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../app_providers.dart';
import '../../data/api/api_client.dart';
import '../../core/bill_escpos.dart';
import '../../core/payment_methods.dart';
import '../../core/tax/tax_engine.dart';
import '../../core/receipt_printer.dart';
import '../../core/app_prefs.dart';
import '../../core/phone.dart';
import '../../core/sale_date.dart';
import '../../core/theme.dart';
import '../../shared/currency.dart';
import '../../data/models/category.dart';
import '../../data/models/customer.dart';
import '../../data/models/customer_order.dart';
import '../../data/models/open_tab.dart';
import '../../data/models/product.dart';
import '../../data/models/sale.dart';
import '../../data/models/store_settings.dart';
import '../../data/repositories/overrides_repository.dart';
import '../auth/auth_controller.dart';
import '../notifications/notifications_bell.dart';
import '../notifications/notifications_controller.dart';
import 'barcode_matching.dart';
import 'cart_controller.dart';
import 'price_cart.dart';
import 'pos_data_controller.dart';
import 'widgets/barcode_listener.dart';
import 'widgets/cart_sidebar.dart';
import 'widgets/cash_drawer_dialog.dart';
import '../../data/repositories/till_repository.dart';
import 'widgets/diagnostics_dialog.dart';
import 'widgets/exchange_dialog.dart';
import 'widgets/held_sales_dialog.dart';
import 'widgets/manager_override_dialog.dart';
import 'widgets/open_tabs_dialog.dart';
import 'widgets/product_grid.dart';
import '../sales/sales_history_screen.dart';
import 'widgets/record_expense_dialog.dart';
import 'widgets/receipt_dialog.dart';
import 'widgets/due_date_dialog.dart';
import '../customers/collect_screen.dart';
import 'widgets/printer_settings_dialog.dart';
import 'widgets/receipt_options_dialog.dart';
import 'widgets/return_dialogs.dart';
import 'widgets/stock_alert_dialogs.dart';
import 'widgets/table_codes_dialog.dart';
import 'widgets/table_orders_dialog.dart';
import 'widgets/sync_status_pill.dart';
import 'widgets/zra_status_pill.dart';
import '../../shared/app_ui.dart';
import '../../shared/toast.dart';

class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key});

  @override
  ConsumerState<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends ConsumerState<PosScreen> {
  bool _offeredTill = false;

  final _searchCtrl = TextEditingController();
  // Focus of the search field, shared with the barcode listener so a scan
  // aimed at a focused search box still registers as a scan.
  final _searchFocus = FocusNode(debugLabel: 'pos-search');
  // Same deal for the cash box: it takes focus as soon as cash is the chosen
  // method, so a scan arriving mid-amount must not be typed into it.
  final _cashFocus = FocusNode(debugLabel: 'pos-cash');
  // Search query as a ValueNotifier so keystrokes only rebuild the catalog
  // pane (search + product grid), not the top bar / cart / checkout.
  final ValueNotifier<String> _query = ValueNotifier<String>('');
  // Needed to open the cart drawer on narrow windows.
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _processing = false;
  bool _modalOpen = false;
  bool _printingBill = false;

  /// The menu section the grid is narrowed to (a category id), or null for the
  /// whole menu. Hospitality only; a shop never sets it.
  String? _section;

  /// The open bill this cart came off, if any. Set when a bill is recalled and
  /// cleared when the sale settles, so every button in the cart — Charge
  /// included — plainly belongs to one table.
  OpenTab? _activeTab;

  /// Is this venue letting customers order from their table at all? Read once
  /// on open: with it off there is no queue to watch and no button to show.
  bool _qrOrdering = false;

  /// Orders waiting on the badge. Polled rather than pushed, so the same
  /// mechanism works on the web app and the phone app — and a till that lost
  /// its connection for a minute catches up by itself.
  int _ordersWaiting = 0;
  Timer? _ordersTimer;

  /// Orders taken straight into the cart (a shop, where there are no bills).
  /// They are marked sold against the sale that settles them; on a venue's
  /// till this stays empty, because there an order goes onto the bill and the
  /// bill's own close marks it.
  final Set<String> _cartOrderIds = <String>{};

  @override
  void initState() {
    super.initState();
    // Trigger initial pull + ensure sync engine is alive.
    Future.microtask(() {
      ref.read(posDataProvider.notifier).initialize();
      ref.read(syncEngineProvider); // instantiate
      _startWatchingTableOrders();
      ref.read(usageBeaconProvider).opened('pos');
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _cashFocus.dispose();
    _query.dispose();
    _ordersTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(posDataProvider);
    final settings = data.settings ?? StoreSettings();
    final auth = ref.watch(authStateProvider);

    // The start of the day: offer to open the till, once, as the web does.
    if (!_offeredTill && data.settings != null) {
      _offeredTill = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _withModal(() => CashDrawerDialog.offerAtStartOfDay(context, ref, settings));
      });
    }

    // Apply the store's tax configuration to the cart whenever settings
    // change. Both halves matter: the rate, and whether shelf prices already
    // contain the tax.
    ref.listen<PosDataState>(posDataProvider, (prev, next) {
      final rate = next.settings?.taxRate ?? 0;
      final inclusive = next.settings?.pricesIncludeTax ?? false;
      final cart = ref.read(cartProvider);
      if (cart.taxRate != rate || cart.pricesIncludeTax != inclusive) {
        ref
            .read(cartProvider.notifier)
            .setTaxConfig(ratePct: rate, pricesIncludeTax: inclusive);
      }

      // Wholesale prices follow the shop's switch and the catalogue they
      // come from, as the web till's do.
      final wholesale = next.settings?.wholesaleEnabled ?? false;
      if (wholesale != (prev?.settings?.wholesaleEnabled ?? false) ||
          !identical(prev?.products, next.products)) {
        ref.read(cartProvider.notifier).setWholesale(enabled: wholesale, products: next.products);
      }

      // Keep the selected tender tied to the store's OWN list. Two cases:
      // nothing chosen yet (pick the first configured method, so the cashier
      // isn't blocked on a tap), and a selection that settings no longer offer
      // — renamed or removed in Settings while the till was open. Left alone,
      // that second case records a method the store cannot report on.
      final methods = (next.settings ?? StoreSettings()).effectiveMethods;
      if (methods.isEmpty) return;
      final chosen = ref.read(cartProvider).paymentMethod;
      final stillOffered =
          chosen != null && methods.any((m) => m.name.toLowerCase() == chosen.toLowerCase());
      if (!stillOffered) {
        ref.read(cartProvider.notifier).setPaymentMethod(methods.first.name);
      }
    });

    // Surface newly arrived notifications as a toast; the bell badge in the
    // top bar tracks the unread count. Watching here also keeps the 30s
    // notification poller alive for the whole signed-in session.
    ref.listen<NotificationsState>(notificationsProvider, (prev, next) {
      final n = next.latestArrival;
      if (prev == null || next.arrivalTick <= prev.arrivalTick || n == null) {
        return;
      }
      Toaster.of(context).show(
        n.title,
        detail: n.message,
        icon: Symbols.notifications_rounded,
      );
    });

    final scheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    // Two panes only while both can be usable at once. Below that the cart is a
    // full-height slide-over: a 320px sidebar wedged next to a 280px catalog
    // served neither, and on very narrow windows the fixed-width sidebar
    // overflowed the row outright.
    final twoPane = width >= twoPaneMinWidth;
    // Between the breakpoint and a wide monitor the sidebar tracks the window
    // instead of jumping, but never below the width the cart rows need.
    final cartWidth = (width * 0.36).clamp(cartMinWidth, cartMaxWidth);

    return BarcodeListener(
      // Pause scanning while a modal is open OR a sale is being finalized, so
      // stray scans can't mutate the cart mid-checkout.
      paused: _modalOpen || _processing,
      captureFocusNodes: [_searchFocus, _cashFocus],
      onScan: (code) {
        // A scan aimed at the focused search box typed itself into the field
        // first — clean it out so the catalog isn't left filtered by a barcode.
        if (_searchFocus.hasFocus) {
          _searchCtrl.clear();
          _query.value = '';
        }
        // Same for the cash box: the scanned digits landed in it before the
        // burst was recognised, and a barcode is not an amount of money.
        if (_cashFocus.hasFocus) {
          ref.read(cartProvider.notifier).setCashReceived(0);
        }
        _handleScan(code, data.products, settings);
      },
      child: CallbackShortcuts(
        bindings: _shortcuts(settings),
        child: Scaffold(
          backgroundColor: scheme.surface,
          appBar: PreferredSize(
            preferredSize: const Size.fromHeight(tillBarHeight),
            child: _TopBar(
              settings: settings,
              userName: auth.session?.user.name ?? '',
              userEmail: auth.session?.user.email ?? '',
              userRole: auth.session?.user.role ?? '',
              canRecordExpenses: auth.session?.user.canRecordExpenses ?? false,
              canPerformReturns: auth.session?.user.canPerformReturns ?? false,
              // The spinner reflects any fetch in flight; only the very first
              // load (no cached data yet) blocks the catalog area itself.
              loading: data.loading || data.refreshing,
              lastUpdated: data.lastUpdated,
              onHeldSales: () => _withModal(() async {
                final before = ref.read(cartProvider).items.isEmpty;
                final bill = await showDialog<OpenTab>(
                  context: context,
                  builder: (_) => const HeldSalesDialog(),
                );
                // A sale was brought back into an empty till: it pays the bill
                // it was held with, or none.
                if (!mounted || !before || ref.read(cartProvider).items.isEmpty) return;
                _releaseCartOrders();
                setState(() => _activeTab = bill);
              }),
              // A venue works from the bills on the floor, so they get their
              // own button rather than hiding in the account menu. Held sales
              // stay available for a till with no connection.
              onOpenBills: settings.isHospitality
                  ? () => _withModal(() => _openBills(settings))
                  : null,
              onPrintBill: settings.isHospitality && _activeTab != null
                  ? () => _printBill(settings)
                  : null,
              activeBillLabel: _activeTab?.label,
              // Only once this shop has switched table ordering on: until
              // then there is no queue, and a button onto an empty one is
              // just another thing to explain.
              onTableOrders:
                  _qrOrdering ? () => _withModal(() => _openTableOrders(settings)) : null,
              ordersWaiting: _ordersWaiting,
              onRefresh: data.loading || data.refreshing
                  ? null
                  : () => ref.read(posDataProvider.notifier).refresh(),
              tillOpen: ref.watch(tillOpenProvider).valueOrNull,
              onCashDrawer: () => _withModal(() async {
                await CashDrawerDialog.show(context, settings);
                ref.invalidate(tillOpenProvider);
              }),
              onCollect: () => _recordPayment(settings),
              onHistory: () => _withModal(() => SalesHistoryScreen.show(context)),
              onMenuSelect: (v) {
                switch (v) {
                  case 'drawer':
                    _withModal(() async {
                      await CashDrawerDialog.show(context, settings);
                      ref.invalidate(tillOpenProvider);
                    });
                  case 'logout':
                    ref.read(cartProvider.notifier).clear();
                    ref.read(authStateProvider.notifier).logout();
                  case 'returns':
                    _processReturn(settings);
                  case 'exchange':
                    _exchangeItems(settings);
                  case 'expense':
                    _withModal(() => RecordExpenseDialog.show(context, settings));
                  case 'receipts':
                    _withModal(_chooseReceiptMode);
                  case 'tablecodes':
                    _withModal(() async {
                      await TableCodesDialog.show(
                        context,
                        settings,
                        auth.session?.user.role == 'admin' ||
                            auth.session?.user.role == 'superadmin',
                      );
                      // The switch may have just been turned on or off.
                      await _startWatchingTableOrders();
                    });
                  case 'printer':
                    _withModal(() => PrinterSettingsDialog.show(context));
                  case 'diagnostics':
                    _withModal(() => showDialog(
                          context: context,
                          builder: (_) => const DiagnosticsDialog(),
                        ));
                  case 'shortcuts':
                    _withModal(() => showDialog(
                          context: context,
                          builder: (_) => const _ShortcutsDialog(),
                        ));
                }
              },
            ),
          ),
          key: _scaffoldKey,
          // Narrow windows: the cart lives in a full-height end drawer, opened
          // from the bar below. Same widget as the inline sidebar, so nothing
          // about the sale differs between layouts.
          endDrawer: twoPane
              ? null
              : Drawer(
                  width: (width * 0.92).clamp(cartMinWidth, cartMaxWidth),
                  backgroundColor: scheme.surfaceContainerLowest,
                  child: SafeArea(
                    child: CartSidebar(
                      settings: settings,
                      customers: data.customers,
                      busy: _processing,
                      onHold: _holdCurrentSale,
                      onClear: _clearCart,
                      onCharge: () => _charge(settings),
                      onInvoice: () => _chargeToInvoice(settings),
                      onClose: () => Navigator.of(context).maybePop(),
                      onSaveToBill: settings.isHospitality
                          ? () => _saveToBill(settings)
                          : null,
                      activeBillLabel: _activeTab?.label,
                    ),
                  ),
                ),
          bottomNavigationBar: twoPane
              ? null
              : CartBar(
                  settings: settings,
                  onOpen: () => _scaffoldKey.currentState?.openEndDrawer(),
                ),
          body: Row(
            children: [
              // Left: catalog. Wrapped in a ValueListenableBuilder so typing in
              // the search box only rebuilds this pane (not the cart/checkout).
              Expanded(
                flex: 7,
                child: ValueListenableBuilder<String>(
                  valueListenable: _query,
                  builder: (context, query, _) {
                    // Not ingredients: they are kitchen stock, never sold.
                    final sellable = data.products.where((p) => p.sellsAtTill).toList();
                    final filtered = _filter(sellable, query);
                    return Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(AppTokens.s4, AppTokens.s1, AppTokens.s4, 0),
                          child: AppSearchField(
                            controller: _searchCtrl,
                            focusNode: _searchFocus,
                            hint: 'Search products or scan a barcode',
                            onChanged: (v) => _query.value = v,
                            // Enter adds the matched product.
                            onSubmitted: (_) => _addFromSearch(sellable, query),
                            onClear: () {
                              _searchCtrl.clear();
                              _query.value = '';
                            },
                          ),
                        ),
                        // Menu sections, in the order the owner arranged them.
                        // A venue's till is navigated by section — Starters,
                        // Mains, Drinks — not by typing a dish name. A shop has
                        // no sections and this strip never renders.
                        if (settings.isHospitality)
                          _MenuSections(
                            sections: _menuSections(data),
                            active: _section,
                            onPick: (id) => setState(() => _section = id),
                          ),
                        if (data.loading)
                          const Expanded(
                            child: Center(
                              child: SizedBox(
                                width: 28,
                                height: 28,
                                child: CircularProgressIndicator(strokeWidth: 2.5),
                              ),
                            ),
                          )
                        else if (data.error != null && data.products.isEmpty)
                          Expanded(
                            child: EmptyState(
                              icon: Symbols.cloud_off_rounded,
                              title: "Couldn't load products",
                              message: data.error,
                              action: FilledButton(
                                onPressed: () => ref.read(posDataProvider.notifier).initialize(),
                                child: const Text('Try again'),
                              ),
                            ),
                          )
                        else
                          Expanded(
                            child: ProductGrid(
                              products: filtered,
                              settings: settings,
                              onProductTap: _addProduct,
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              // Right: cart + checkout column
              if (twoPane)
                Container(
                  width: cartWidth,
                  margin: const EdgeInsets.only(right: AppTokens.s3, bottom: AppTokens.s3),
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppTokens.radiusLg),
                    color: scheme.surfaceContainerLowest,
                  ),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppTokens.radiusLg),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: CartSidebar(
                    settings: settings,
                    customers: data.customers,
                    busy: _processing,
                    cashFocusNode: _cashFocus,
                    onHold: _holdCurrentSale,
                    onClear: _clearCart,
                    onCharge: () => _charge(settings),
                    onInvoice: () => _chargeToInvoice(settings),
                    onSaveToBill: settings.isHospitality
                        ? () => _saveToBill(settings)
                        : null,
                    activeBillLabel: _activeTab?.label,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// F2..F5 select the store's first four payment methods, so switching from
  /// cash to card never needs the mouse.
  static const _methodKeys = [
    LogicalKeyboardKey.f2,
    LogicalKeyboardKey.f3,
    LogicalKeyboardKey.f4,
    LogicalKeyboardKey.f5,
  ];

  /// Empty the basket, with a way back: the button sits beside things a
  /// cashier presses all day, and a full basket is minutes of work.
  void _clearCart() {
    final before = ref.read(cartProvider);
    if (before.items.isEmpty) return;
    // Anything taken off the queue into this cart goes back on it: the table
    // is still waiting to be served by somebody. Those cannot be undone here,
    // because another till may take the order in the meantime.
    final hadOrders = _cartOrderIds.isNotEmpty;
    _releaseCartOrders();
    // Left set, the next customer's sale closed this table's bill unpaid.
    final tab = _activeTab;
    setState(() => _activeTab = null);
    ref.read(cartProvider.notifier).clear();
    Toaster.of(context).show(
      'Cart cleared',
      action: hadOrders
          ? null
          : ToastAction('Undo', () {
              // Not over a sale that has been started since.
              if (ref.read(cartProvider).items.isEmpty) {
                ref.read(cartProvider.notifier).restore(before);
                if (mounted) setState(() => _activeTab = tab);
              }
            }),
    );
  }

  Map<ShortcutActivator, VoidCallback> _shortcuts(StoreSettings settings) {
    final methods = settings.effectiveMethods;
    return {
      for (var i = 0; i < methods.length && i < _methodKeys.length; i++)
        SingleActivator(_methodKeys[i]): () {
          ref.read(cartProvider.notifier).setPaymentMethod(methods[i].name);
        },
      const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
        // Read the cart fresh on each press — _charge has its own re-entrancy
        // guard, so this just avoids acting on an empty cart.
        final cart = ref.read(cartProvider);
        if (cart.items.isEmpty || _processing) return;
        // The same rule the Charge button follows: cash has to be counted in
        // first, or the sale is banked with no cash received against it.
        if (settings.isCashMethod(cart.paymentMethod) && cart.cashReceived < cart.totals().total) {
          _cashFocus.requestFocus();
          _say('Enter the cash received first.', bad: true);
          return;
        }
        _charge(settings);
      },
      const SingleActivator(LogicalKeyboardKey.keyH, control: true): () {
        if (ref.read(cartProvider).items.isNotEmpty) _holdCurrentSale();
      },
      const SingleActivator(LogicalKeyboardKey.keyL, control: true): () {
        _clearCart();
      },
      const SingleActivator(LogicalKeyboardKey.f1): () {
        _withModal(() => showDialog(context: context, builder: (_) => const DiagnosticsDialog()));
      },
    };
  }

  List<Product> _filter(List<Product> all, String q) {
    // The chosen menu section narrows the grid; searching ignores it, because
    // a cashier typing a dish name wants the dish, not an argument about which
    // tab it is filed under.
    final section = _section;
    final scoped = (section == null || q.trim().isNotEmpty)
        ? all
        : all.where((p) => p.categoryId == section).toList();
    if (q.trim().isEmpty) return scoped;
    final n = q.trim().toLowerCase();
    return scoped.where((p) =>
        p.name.toLowerCase().contains(n) ||
        p.sku.toLowerCase().contains(n) ||
        (p.barcode ?? '').toLowerCase().contains(n)).toList();
  }

  /// Menu sections worth showing as tabs: in the owner's order, not hidden,
  /// and holding something sellable. A tab that opens onto an empty grid is a
  /// dead end, and a menu accumulates sections for things that are off today.
  List<Category> _menuSections(PosDataState data) {
    final sellable = <String>{
      for (final p in data.products)
        if (p.isActive && p.sellsAtTill && p.price > 0 && p.categoryId != null) p.categoryId!,
    };
    final sections = data.categories
        .where((c) => !c.isHidden && sellable.contains(c.id))
        .toList()
      ..sort((a, b) {
        final byOrder = a.sortOrder.compareTo(b.sortOrder);
        return byOrder != 0 ? byOrder : a.name.compareTo(b.name);
      });
    return sections;
  }

  /// Enter in the search box adds the item, so a typed sale never needs the
  /// mouse either. Deliberately conservative about WHICH item: an exact code
  /// wins, then a sole match; anything more ambiguous asks for another letter
  /// rather than guessing and ringing up the wrong thing.
  void _addFromSearch(List<Product> all, String query) {
    final q = query.trim();
    if (q.isEmpty) return;
    final lower = q.toLowerCase();

    final exact = all.where((p) =>
        p.sku.toLowerCase() == lower || (p.barcode ?? '').toLowerCase() == lower);
    final matches = _filter(all, q);
    final pick = exact.isNotEmpty
        ? exact.first
        : (matches.length == 1 ? matches.first : null);

    if (pick == null) {
      Toaster.of(context).show(matches.isEmpty
              ? 'No product matches “$q”'
              : '${matches.length} matches\nKeep typing, or tap one.');
      return;
    }

    _addProduct(pick);
    // Clear for the next item, mirroring what a scan does.
    _searchCtrl.clear();
    _query.value = '';
  }

  /// The first thing into an empty till is a new sale. A bill or a table order
  /// whose lines were all taken out must not be closed by it.
  void _startIfEmpty() {
    if (ref.read(cartProvider).items.isNotEmpty) return;
    _releaseCartOrders();
    if (_activeTab != null) setState(() => _activeTab = null);
  }

  void _addProduct(Product product, {double? units}) {
    final settings = ref.read(posDataProvider).settings ?? StoreSettings();
    _startIfEmpty();
    final err = ref.read(cartProvider.notifier).addProduct(product, units: units);
    if (err == 'Out of stock') {
      _withModal(() => OutOfStockDialog.show(context, product, settings));
      return;
    }
    if (err != null) {
      Toaster.of(context).show('${product.name}: $err', problem: true);
      return;
    }
    // Low-stock check: fire once when crossing the reorder threshold.
    final reorder = product.reorderPoint;
    if (reorder != null) {
      final inCart = ref
          .read(cartProvider)
          .items
          .where((i) => i.productId == product.id)
          .fold<double>(0, (s, i) => s + i.quantity);
      final remaining = product.stock - inCart;
      final justCrossed = (remaining <= reorder) && (remaining + product.step > reorder);
      if (justCrossed && !_modalOpen) {
        _withModal(() => LowStockAlertDialog.show(context, product, remaining));
      }
    }
  }

  void _handleScan(String code, List<Product> products, StoreSettings settings) {
    final trimmed = code.trim();
    // A member's card, not a product: it says who the sale is for.
    final member = memberCardNumber(trimmed);
    if (member != null) {
      _attachCard(member);
      return;
    }
    final product = findProductForCode(trimmed, products);
    // A carton's own barcode, in a shop that sells wholesale: the whole
    // carton goes on, in units.
    final pack = product == null && settings.wholesaleEnabled ? packForCode(products, trimmed) : null;
    if (pack != null) {
      _addProduct(pack.product, units: pack.pack.units);
      Toaster.of(context).show('Added: 1 × ${pack.pack.name} of ${pack.product.name}');
      return;
    }
    if (product == null) {
      Toaster.of(context).show('No product for code "$trimmed"', problem: true);
      return;
    }
    _addProduct(product);
  }

  void _attachCard(String number) {
    if (number.isEmpty) {
      _say('That card could not be read\nKey the number in instead.', bad: true);
      return;
    }
    final cart = ref.read(cartProvider.notifier);
    final known = ref
        .read(posDataProvider)
        .customers
        .where((c) => samePhone(c.phone, number))
        .firstOrNull;
    cart.setCustomer(known);
    // Unknown here is not unknown to the shop: the number rides on the sale
    // and the server finds or writes the customer when it lands.
    if (known == null) cart.setCustomerPhone(number);
    _say(known == null ? 'Member added to this sale.' : '${known.name} is on this sale.');
  }

  /// Park the cart. Any table order in it goes back to the queue first: a
  /// held sale is this till's private copy, and an order left "taken" against
  /// it is invisible to everyone else on the floor.
  Future<void> _holdCurrentSale() async {
    if (_processing) return;
    final cart = ref.read(cartProvider);
    if (cart.items.isEmpty) return;
    // Snapshot the cart and clear it synchronously, so a rapid second tap (or
    // Ctrl+H) sees an empty cart and can't hold the same items twice.
    final cartJson = HeldCart.encode(cart, bill: _activeTab);
    ref.read(cartProvider.notifier).clear();
    setState(() => _activeTab = null);
    _releaseCartOrders();
    await ref.read(appDatabaseProvider).addHeldSale(cartJson);
    if (mounted) {
      Toaster.of(context).show('Sale held');
    }
  }

  // --- Open bills ------------------------------------------------------

  /// Put what's in the cart onto a bill and clear the till.
  ///
  /// The move a venue makes constantly: the order is taken, it goes on the
  /// table's bill, and the waiter walks away to the next table. Adding to the
  /// bill the cart came from needs no name; a fresh bill asks for one.
  Future<void> _saveToBill(StoreSettings settings) async {
    if (_processing) return;
    final cart = ref.read(cartProvider);
    if (cart.items.isEmpty) {
      _say('Nothing to put on a bill yet.', bad: true);
      return;
    }

    final existing = _activeTab;
    String? label;
    if (existing == null) {
      label = await showDialog<String>(
        context: context,
        builder: (_) => BillLabelDialog(noun: settings.billNoun),
      );
      if (label == null || label.trim().isEmpty) return;
    }

    // A cart that came off this bill is mostly on it already. Sent whole, the
    // table was charged for everything twice.
    final items = [for (final i in cart.items) (productId: i.productId, quantity: i.quantity)];
    final lines = existing == null
        ? [for (final i in items) {'productId': i.productId, 'quantity': i.quantity}]
        : existing.newIn(items);
    if (lines == null) {
      _say(
        'Something from ${existing!.label} was taken out of the cart\n'
        'Clear the cart, then add the new items on their own.',
        bad: true,
      );
      return;
    }
    if (lines.isEmpty) {
      _say('Everything here is already on ${existing!.label}.');
      return;
    }

    setState(() => _processing = true);
    try {
      final repo = ref.read(tabsRepositoryProvider);
      final tab = existing != null
          ? await repo.addItems(existing.id, lines)
          : await repo.open(label: label!.trim(), items: lines);
      ref.read(cartProvider.notifier).clear();
      _searchCtrl.clear();
      _query.value = '';
      if (!mounted) return;
      setState(() => _activeTab = null);
      _say('Saved to ${tab.label}.');
    } on ApiException catch (e) {
      _say(e.message, bad: true);
    } catch (_) {
      // Bills are shared, so they are online only — say which it is rather
      // than letting the waiter think the order was saved.
      _say('Not saved to a bill\nNo connection. The order is still in the cart.', bad: true);
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  /// Show the bills on the floor, and bring the chosen one to the till.
  ///
  /// Prices come off the BILL, not the catalog: each line was frozen when it
  /// was ordered, so a menu reprice since then does not change what this table
  /// is charged.
  Future<void> _openBills(StoreSettings settings) async {
    if (ref.read(cartProvider).items.isNotEmpty) {
      _say('Finish or clear the current sale first.', bad: true);
      return;
    }
    final picked = await showDialog<OpenTab>(
      context: context,
      builder: (_) => OpenTabsDialog(settings: settings),
    );
    if (picked == null || !mounted) return;

    final products = ref.read(posDataProvider).products;
    final cart = ref.read(cartProvider.notifier);
    cart.clear();
    for (final line in picked.items) {
      final product = products.where((p) => p.id == line.productId).toList();
      cart.addLine(CartItem(
        productId: line.productId ?? '',
        name: line.name,
        sku: line.sku ?? (product.isEmpty ? '' : product.first.sku),
        price: line.price,
        quantity: line.quantity,
        // Only the stock figure is read fresh; it is the one thing that
        // genuinely moved since the order was taken.
        stock: product.isEmpty ? line.quantity : product.first.stock,
        unitOfMeasure: line.unitOfMeasure,
        costPrice: line.costPrice ?? (product.isEmpty ? null : product.first.costPrice),
        trackStock: line.trackStock,
        // The bill's own class, falling back to the catalog. A bill opened
        // before the column existed carries none.
        taxClass: normalizeTaxClass(
          line.taxClass ?? (product.isEmpty ? null : product.first.taxClass),
        ),
      ));
    }
    // The table may be a member who ordered from their own phone: carry them
    // and the reward they were promised onto the sale, or they pay full price
    // and earn nothing.
    _attachMember(picked.customerId, picked.customerName, null);
    _applyOffer(picked.offerDiscountPercent, picked.offerLabel);
    setState(() => _activeTab = picked);
    _say('${picked.label} is on the till.');
  }

  /// "I am taking payment for this." Returns false when another till got there
  /// first, or when there is no connection — in both cases no sale is posted.
  Future<bool> _claimBill(OpenTab tab) async {
    try {
      final repo = ref.read(tabsRepositoryProvider);
      final now = await repo.claim(tab.id);
      if (mapEquals(now.lines, tab.lines)) return true;
      // Another till added a round after this one read the bill. Charged as it
      // stands, that round would be closed with the bill and never paid.
      await _handBackBill(tab);
      _say('${tab.label} has changed\nClear the cart and open the bill again.', bad: true);
      return false;
    } on ApiException catch (e) {
      _say(e.message, bad: true);
      return false;
    } catch (_) {
      _say('No connection\nA shared bill cannot be settled offline.', bad: true);
      return false;
    }
  }

  /// No sale happened, so the table must not be left "being paid".
  Future<void> _handBackBill(OpenTab tab) async {
    try {
      await ref.read(tabsRepositoryProvider).release(tab.id);
    } catch (_) {
      // Any till can release it.
    }
  }

  /// The money is taken, so the bill must not stay on the floor.
  ///
  /// The queue is drained first because the server will only close a bill
  /// against a sale it can see. Retried a couple of times: a blip here leaves
  /// a paid table looking unpaid, and the close is idempotent for the same
  /// sale.
  Future<void> _closeBill(OpenTab tab, String saleId) async {
    final repo = ref.read(tabsRepositoryProvider);
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        await ref.read(syncEngineProvider).drain();
        await repo.close(tab.id, saleId);
        if (mounted) setState(() => _activeTab = null);
        return;
      } catch (_) {
        await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
      }
    }
    // Named, with the sale, so it can be finished by hand rather than guessed
    // at. Off this till: the next sale here is somebody else's.
    if (mounted) setState(() => _activeTab = null);
    _say('${tab.label} still shows as open\nThe sale is saved. Settle the bill against sale $saleId.',
        bad: true, keep: true);
  }

  // --- Orders customers send in themselves -----------------------------

  /// Is table ordering on here, and how many orders are waiting?
  ///
  /// One settings read, then a poll of the queue. Polling rather than a socket
  /// because the web app and the phone app do the same, and one mechanism that
  /// works everywhere beats three that each fail differently.
  Future<void> _startWatchingTableOrders() async {
    try {
      final qr = await ref.read(qrOrdersRepositoryProvider).getSettings();
      if (!mounted) return;
      setState(() => _qrOrdering = qr.enabled);
      if (!qr.enabled) return;
    } catch (_) {
      // Off, offline, or not on this plan: no queue, no button, no noise.
      return;
    }
    await _refreshOrderCount();
    _ordersTimer?.cancel();
    _ordersTimer = Timer.periodic(const Duration(seconds: 15), (_) => _refreshOrderCount());
  }

  Future<void> _refreshOrderCount() async {
    try {
      final orders =
          await ref.read(qrOrdersRepositoryProvider).listOrders(status: 'pending');
      if (!mounted) return;
      setState(() => _ordersWaiting = orders.length);
    } catch (_) {
      // A blip must not blank the badge: the last known count is better than a
      // zero that says "nothing waiting" when three tables are.
    }
  }

  Future<void> _openTableOrders(StoreSettings settings) async {
    await showDialog<void>(
      context: context,
      builder: (_) => TableOrdersDialog(
        settings: settings,
        acceptLabel: settings.isHospitality
            ? 'Accept onto the ${settings.billNoun.toLowerCase()}'
            : 'Accept and ring up',
        onAccept: (order) => _takeOrder(order, settings),
      ),
    );
    await _refreshOrderCount();
  }

  /// Take an order off the queue.
  ///
  /// A venue puts it on the table's bill — merging with a bill already open
  /// for that table — and the bill's own close marks it sold. A shop has no
  /// bills, so the order comes into the cart instead and is marked sold
  /// against the sale that settles it. Same server call either way; only
  /// `intoTab` differs.
  Future<bool> _takeOrder(CustomerOrder order, StoreSettings settings) async {
    final intoTab = settings.isHospitality;
    try {
      final taken = await ref
          .read(qrOrdersRepositoryProvider)
          .accept(order.id, intoTab: intoTab);
      if (!mounted) return true;

      if (intoTab) {
        _say(
          '${order.tableLabel} added to the '
          '${settings.billNoun.toLowerCase()}\nOpen bills to take payment.',
        );
        return true;
      }

      // Into the cart: the lines at the prices the customer was shown, their
      // membership so the sale earns them their points, and the reward they
      // were promised as the sale's discount.
      _loadOrderIntoCart(taken.order);
      _cartOrderIds.add(taken.order.id);
      _say('${order.tableLabel} is on the till\nTake payment to finish it.');
      return true;
    } on ApiException catch (e) {
      _say(e.message, bad: true);
      return false;
    } catch (_) {
      _say('No connection\nTable orders are shared, so they need one.', bad: true);
      return false;
    }
  }

  void _loadOrderIntoCart(CustomerOrder order) {
    final products = ref.read(posDataProvider).products;
    _startIfEmpty();
    final cart = ref.read(cartProvider.notifier);
    for (final line in order.items) {
      final match = products.where((p) => p.id == line.productId).toList();
      cart.addLine(CartItem(
        productId: line.productId ?? '',
        name: line.name,
        sku: line.sku ?? (match.isEmpty ? '' : match.first.sku),
        // The price the customer was shown, not today's menu.
        price: line.price,
        quantity: line.quantity,
        stock: match.isEmpty ? line.quantity : match.first.stock,
        unitOfMeasure: line.unitOfMeasure ?? 'unit',
        costPrice: line.costPrice ?? (match.isEmpty ? null : match.first.costPrice),
        trackStock: line.trackStock,
        taxClass: normalizeTaxClass(
          line.taxClass ?? (match.isEmpty ? null : match.first.taxClass),
        ),
      ));
    }
    _attachMember(order.customerId, order.customerName, order.customerPhone);
    _applyOffer(order.offerDiscountPercent, order.offerLabel);
  }

  /// Put the member on the sale. Without this they would order as a member,
  /// pay, and earn nothing — the points come from the sale's customer.
  void _attachMember(String? customerId, String? name, String? phone) {
    if (customerId == null || customerId.isEmpty) return;
    final known = ref
        .read(posDataProvider)
        .customers
        .where((c) => c.id == customerId)
        .toList();
    ref.read(cartProvider.notifier).setCustomer(
          known.isNotEmpty
              ? known.first
              // A member who joined minutes ago is not in this till's cache
              // yet. The id is the server's, so the sale lands on the right
              // record whether or not the name has reached us.
              : Customer(
                  id: customerId,
                  name: (name == null || name.isEmpty) ? 'Member' : name,
                  phone: phone,
                ),
        );
  }

  /// The reward the customer has already been promised, as the sale's
  /// discount. Anything the cashier has keyed in by hand wins: they are the
  /// one looking at the table.
  void _applyOffer(double? percent, String? label) {
    if (percent == null || percent <= 0) return;
    if (ref.read(cartProvider).discount > 0) return;
    ref.read(cartProvider.notifier).setDiscount(percent, DiscountType.percentage);
    if (label != null && label.isNotEmpty) _say('$label applied.');
  }

  /// The sale is banked, so every order it settled is sold.
  ///
  /// The queue is drained first because the server will only mark an order
  /// against a sale it can see, and it is retried: a blip here leaves a table
  /// that has paid still showing as waiting on their own phone.
  Future<void> _markOrdersSold(String saleId) async {
    if (_cartOrderIds.isEmpty) return;
    final ids = _cartOrderIds.toList();
    _cartOrderIds.clear();
    final repo = ref.read(qrOrdersRepositoryProvider);
    for (final id in ids) {
      var done = false;
      for (var attempt = 0; attempt < 3 && !done; attempt++) {
        try {
          await ref.read(syncEngineProvider).drain();
          await repo.fulfill(id, saleId);
          done = true;
        } catch (_) {
          await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
        }
      }
      if (!done) {
        _say(
          'A table order still shows as waiting\n'
          'It is paid. Settle it against sale $saleId.',
          bad: true,
          keep: true,
        );
      }
    }
    await _refreshOrderCount();
  }

  /// The cart is being emptied without a sale, so the orders in it go back to
  /// the queue rather than sitting as "taken" while the table waits.
  void _releaseCartOrders() {
    if (_cartOrderIds.isEmpty) return;
    final ids = _cartOrderIds.toList();
    _cartOrderIds.clear();
    final repo = ref.read(qrOrdersRepositoryProvider);
    for (final id in ids) {
      unawaited(() async {
        // Best effort: if it fails the order stays taken, and any till can
        // hand it back from the queue by hand.
        try {
          await repo.release(id);
        } catch (_) {}
      }());
    }
    unawaited(_refreshOrderCount());
  }

  /// Print the bill — what is owed, before any money changes hands.
  Future<void> _printBill(StoreSettings settings) async {
    final tab = _activeTab;
    if (tab == null) return;
    // Two clicks used to put two bills in front of the same table.
    if (_printingBill) return;
    _printingBill = true;
    try {
      // Re-read the bill first: another till may have added a round since
      // this one was brought over, and a bill that is short by a drink is the
      // one document the table will check.
      final fresh = await ref.read(tabsRepositoryProvider).get(tab.id);
      final printer = ref.read(receiptPrinterProvider);
      final bytes = buildBillEscPos(fresh, settings, paperWidth: printer.paperWidth);
      await printer.printBytes(bytes);
      _say('Bill printed for ${fresh.label}.');
    } on ApiException catch (e) {
      _say(e.message, bad: true);
    } catch (e) {
      _say('Could not print the bill\n$e', bad: true);
    } finally {
      _printingBill = false;
    }
  }

  void _say(String message, {bool bad = false, bool keep = false}) {
    if (!mounted) return;
    Toaster.of(context).show(message, problem: bad, keep: keep);
  }

  /// Ask a manager, if this store's limits put the discount out of the
  /// cashier's hands.
  ///
  /// Asked HERE, before the sale is written, for the reason a till is
  /// offline-first: the server refuses an over-limit discount with a 403, and
  /// by the time a queued sale is pushed the customer has paid and gone. The
  /// cashier can fetch a manager while someone is still standing at the
  /// counter; a sync two hours later cannot.
  ///
  /// Returns the approval to put on the sale, or null when none is needed.
  /// Throws [_OverrideDeclined] when one is needed and was not given, which
  /// stops the sale rather than letting it through unapproved.
  Future<String?> _approvalForDiscount(StoreSettings settings) async {
    final cart = ref.read(cartProvider);
    final totals = cart.totals();
    if (totals.discountAmount <= 0) return null;

    var thresholds = await ref.read(overrideThresholdsProvider.future);
    if (!thresholds.known) {
      // The limits were never fetched — the till opened with no connection.
      // Ask again now rather than go the whole shift without preflighting,
      // which would leave every discounted sale to be refused on sync. Still
      // only a courtesy: if this fails too the sale goes ahead and the server
      // remains the one that refuses.
      ref.invalidate(overrideThresholdsProvider);
      thresholds = await ref.read(overrideThresholdsProvider.future);
    }
    // The same two figures the server uses, so the answer agrees with it.
    final pct = discountPercentOf(totals.discountAmount, cart.grossSubtotal);
    if (!thresholds.requires(OverrideAction.discount, pct)) return null;
    if (!mounted) throw const _OverrideDeclined();

    final granted = await showManagerOverrideDialog(
      context,
      action: OverrideAction.discount,
      amount: pct,
      amountLabel:
          '${_trimPct(pct)}% off  (${formatCurrency(totals.discountAmount, settings)})',
    );
    if (granted == null) throw const _OverrideDeclined();
    return granted.id;
  }

  static String _trimPct(double pct) => pct == pct.roundToDouble()
      ? pct.toStringAsFixed(0)
      : pct.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');

  Future<void> _charge(StoreSettings settings) async {
    // Re-entrancy guard. _processing is set synchronously below (before the
    // first await), so a second tap / Ctrl+Enter that arrives before the button
    // visually disables returns here instead of finalizing a duplicate sale.
    if (_processing) return;
    final cart = ref.read(cartProvider);
    final totals = cart.totals();
    if (cart.items.isEmpty || cart.paymentMethod == null) return;

    setState(() => _processing = true);
    try {
      // Before any money is recorded. A discount past the store's limit is a
      // manager's decision, and the only moment a manager can be fetched is
      // while the customer is still at the counter.
      final overrideId = await _approvalForDiscount(settings);

      final isCash = settings.isCashMethod(cart.paymentMethod);
      // Gross cash in / change out is recorded for an ordinary cash sale, but
      // NOT for an exchange. The server posts those two figures to the cash
      // account INSTEAD of the amount paid, and on an exchange only the
      // difference physically crosses the counter — the ledger would then show
      // a K15 cash debit against K45 of revenue and refuse to balance. Leaving
      // them off makes the server debit the amount paid, which the return's own
      // refund nets back down to the K15 that really moved.
      final recordGrossCash = isCash && totals.exchangeCredit <= 0;
      final cashReceived = recordGrossCash ? cart.cashReceived : null;
      final changeDue = recordGrossCash
          ? (cart.cashReceived - totals.total).clamp(0, double.infinity).toDouble()
          : null;

      // An exchange pays for part (or all) of the sale with goods already paid
      // for, so it is recorded as its own tender line. Booking the whole total
      // as cash would show money entering the drawer that never did — the
      // refund from the return is what balances it.
      final stamp = saleTimestampFor(ref.read(saleDateProvider));
      final payments = <Payment>[
        if (totals.exchangeCredit > 0)
          Payment(
            id: '${DateTime.now().millisecondsSinceEpoch}-x',
            date: stamp,
            amount: totals.exchangeCredit,
            method: 'Exchange credit',
            reference: cart.exchangeSaleId,
          ),
        if (totals.total > 0)
          Payment(
            id: DateTime.now().millisecondsSinceEpoch.toString(),
            date: stamp,
            amount: totals.total,
            method: cart.paymentMethod!,
            // What the sale is matched to the operator's statement by.
            reference: settings.isMobileMoneyMethod(cart.paymentMethod)
                ? manualMobileMoneyReference(cart.mobileMoneyId)
                : null,
          ),
      ];

      // The sale is worth the GOODS, not just the cash difference. Recording
      // only the difference would net revenue down twice — once by the return's
      // refund, again by a shrunken sale — and the exchange would look like the
      // shop gave the stock away.
      final saleValue = totals.total + totals.exchangeCredit;

      final salesRepo = ref.read(salesRepositoryProvider);
      final sale = salesRepo.buildSale(
        timestamp: stamp,
        cart: cart.items,
        subtotal: totals.subtotal,
        tax: totals.tax,
        discount: totals.discountAmount,
        total: saleValue,
        amountPaid: saleValue,
        paymentStatus: 'paid',
        storeCreditUsed: totals.appliedStoreCredit,
        customerId: cart.customer?.id,
        customerName: cart.customer?.name,
        // Taken at the till. With no connection the customer's id is a local
        // one the server has never seen, so the number is what lets the
        // server put this sale against the right customer when it lands.
        customerPhone: cart.customerPhone ?? cart.customer?.phone,
        cashReceived: cashReceived,
        changeDue: changeDue,
        payments: payments,
        tabLabel: _activeTab?.label,
        overrideId: overrideId,
        soldBy: ref.read(authStateProvider).session?.user.soldByToken,
      );

      // A bill is CLAIMED before any money is recorded. Two waiters who both
      // tap Charge on Table 4 would otherwise each post a correct-looking sale
      // and the table would be charged twice, with two valid receipts. The
      // server hands the claim to one of them and refuses the other — and a
      // till with no connection is stopped here, before the sale, rather than
      // queueing a payment for a bill other devices can still add to.
      final tab = _activeTab;
      if (tab != null && !await _claimBill(tab)) {
        setState(() => _processing = false);
        return;
      }

      await _bank(salesRepo, sale, tab);

      // Close the loop on an exchange: the return recorded the full value of
      // what came back, and only now is it known how much of that the
      // replacements covered. The remainder is the cash that actually left the
      // drawer, which an end-of-shift count needs to see.
      final exchangeReturnId = cart.exchangeReturnId;
      if (exchangeReturnId != null && totals.exchangeCredit > 0) {
        await salesRepo.reportExchangeCreditApplied(
          returnId: exchangeReturnId,
          applied: totals.exchangeCredit,
        );
      }

      // Best-effort immediate push (offline-safe — queue takes over otherwise).
      // A settled bill is the exception: the server will only close a bill
      // against a sale it can see, so that push is awaited rather than fired
      // and forgotten.
      if (tab != null) {
        // A bill's close marks every table order on it sold, in the same
        // transaction, so nothing here can leave the two disagreeing.
        await _closeBill(tab, sale.transactionId);
      } else {
        unawaited(ref.read(syncEngineProvider).drain());
        // No bill: the orders came straight into this cart, so this sale is
        // what settles them.
        await _markOrdersSold(sale.transactionId);
      }

      ref.read(cartProvider.notifier).clear();
      _searchCtrl.clear();
      _query.value = '';

      if (!mounted) return;
      await _finishReceipt(sale, settings);
    } on _OverrideDeclined {
      // Nothing was recorded, and nothing is said: the cashier has just
      // dismissed the dialog that explained why, and the basket is still on
      // the till for them to change the discount or fetch a manager.
    } catch (e) {
      if (mounted) {
        Toaster.of(context).show('Sale failed', detail: '$e', problem: true);
      }
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  /// Save the sale here, or hand its bill back if that fails.
  Future<void> _bank(SalesRepository sales, Sale sale, OpenTab? tab) async {
    try {
      await sales.finalizeSale(sale);
    } catch (_) {
      if (tab != null) await _handBackBill(tab);
      rethrow;
    }
  }

  /// Complete the sale as an INVOICE: goods leave now, the customer settles
  /// later. The sale is banked unpaid, the amount lands on the customer's
  /// account (the server adds it to `account_balance`), due on the day the
  /// cashier chooses — matching the web POS's "Pay later".
  ///
  /// No payment row is written: nothing was tendered. Recording the payment
  /// when it arrives is what closes the invoice.
  /// Raise the basket as an unpaid invoice. Answers true only if the invoice
  /// was actually created, so the caller can undo what the flow set up when the
  /// cashier cancels.
  Future<bool> _chargeToInvoice(StoreSettings settings) async {
    if (_processing) return false;
    final cart = ref.read(cartProvider);
    final totals = cart.totals();
    if (cart.items.isEmpty) return false;
    // An invoice has to be billed to somebody — without a customer there is no
    // account to charge and no one to chase.
    if (cart.customer == null) return false;

    // Cancel, Escape, or a tap outside all mean the same thing: don't invoice.
    final soldOn = ref.read(saleDateProvider);
    final due = await DueDateDialog.show(
      context,
      soldOn: soldOn,
      customerName: cart.customer!.name,
      amount: formatCurrency(totals.total, settings),
    );
    if (due == null || !mounted) return false;

    setState(() => _processing = true);
    try {
      // An invoiced sale is discounted the same way a paid one is, so it needs
      // the same approval — and the server refuses it identically.
      final overrideId = await _approvalForDiscount(settings);

      final salesRepo = ref.read(salesRepositoryProvider);
      final sale = salesRepo.buildSale(
        timestamp: saleTimestampFor(soldOn),
        cart: cart.items,
        subtotal: totals.subtotal,
        tax: totals.tax,
        discount: totals.discountAmount,
        total: totals.total,
        amountPaid: 0,
        paymentStatus: 'unpaid',
        storeCreditUsed: totals.appliedStoreCredit,
        customerId: cart.customer!.id,
        customerName: cart.customer!.name,
        customerPhone: cart.customerPhone ?? cart.customer!.phone,
        dueDate: isoDay(due),
        payments: const [],
        tabLabel: _activeTab?.label,
        overrideId: overrideId,
        soldBy: ref.read(authStateProvider).session?.user.soldByToken,
      );

      // A bill put on account is settled like a paid one: claimed first, closed
      // after. Left open, the table could be charged for the same goods again.
      final tab = _activeTab;
      if (tab != null && !await _claimBill(tab)) return false;

      await _bank(salesRepo, sale, tab);
      // Goods have left, so the order is fulfilled — whether the money comes
      // now or later.
      if (tab != null) {
        await _closeBill(tab, sale.transactionId);
      } else {
        unawaited(ref.read(syncEngineProvider).drain());
        await _markOrdersSold(sale.transactionId);
      }

      ref.read(cartProvider.notifier).clear();
      _searchCtrl.clear();
      _query.value = '';

      if (!mounted) return true;
      Toaster.of(context).show(
        'Invoiced ${formatCurrency(totals.total, settings)}',
        detail: 'To ${sale.customerName}.',
      );
      await _finishReceipt(sale, settings, invoiced: true);
      // The sale is on the books either way — the receipt step is after the
      // fact and must not read as a failure.
      return true;
    } on _OverrideDeclined {
      // See _charge: the cashier has just declined to get an approval, and the
      // basket is untouched.
      return false;
    } catch (e) {
      if (mounted) {
        Toaster.of(context).show('Invoice failed', detail: '$e', problem: true);
      }
      return false;
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  /// What happens once the sale is banked, per the till's own preference
  /// ([AppPrefs.receiptMode]). A counter that never prints shouldn't have to
  /// dismiss a dialog on every customer.
  Future<void> _finishReceipt(Sale sale, StoreSettings settings, {bool invoiced = false}) async {
    final mode = ref.read(appPrefsProvider).receiptMode;
    final attendedBy = ref.read(authStateProvider).session?.user.name;

    Future<void> openDialog() async {
      _modalOpen = true;
      await showDialog(
        context: context,
        builder: (_) => ReceiptDialog(
          sale: sale,
          settings: settings,
          // Same line the web receipt prints from `sales.attended_by`.
          attendedBy: attendedBy,
        ),
      );
      _modalOpen = false;
    }

    switch (mode) {
      case ReceiptMode.ask:
        await openDialog();
      case ReceiptMode.print:
        try {
          final printer = ref.read(receiptPrinterProvider);
          // Picks the transport this till is set to — raw ESC/POS to a thermal
          // printer, or a rendered page for a driver printer.
          await printer.printReceipt(sale, settings, attendedBy: attendedBy);
        } catch (e) {
          // A jammed or missing printer must not cost the sale — it is already
          // banked. Offer the receipt on screen instead, and say what went
          // wrong so the counter can fix it rather than guess.
          if (!mounted) return;
          Toaster.of(context).show(
            e is PrintFailure ? e.message : 'Could not print the receipt',
            problem: true,
            action: ToastAction('Show', openDialog),
          );
        }
      case ReceiptMode.skip:
        if (!mounted) return;
        Toaster.of(context).show(
          '${invoiced ? 'Invoiced' : 'Sale complete ·'} ${formatCurrency(sale.total, settings)}',
          detail: invoiced ? 'To ${sale.customerName}.' : null,
          action: ToastAction('Receipt', openDialog),
        );
    }
  }

  Future<void> _chooseReceiptMode() async {
    final prefs = ref.read(appPrefsProvider);
    final chosen = await ReceiptOptionsDialog.show(context, prefs.receiptMode);
    if (chosen == null) return;
    await prefs.setReceiptMode(chosen);
    if (!mounted) return;
    setState(() {}); // reflect the choice if anything on screen reads it
  }

  /// Opens a modal, and refuses to open a second one while the first is up.
  ///
  /// Every toolbar action on the till goes through here. A double-click on one
  /// of those buttons used to stack two identical dialogs — and because each
  /// is answered separately, two refunds, two expenses, two of whatever was
  /// behind the button. `_modalOpen` is set before the first await, so the
  /// second click is dropped in the frame it arrives in.
  Future<void> _withModal(Future<dynamic> Function() opener) async {
    if (_modalOpen) return;
    _modalOpen = true;
    try {
      await opener();
    } finally {
      _modalOpen = false;
    }
  }

  Future<void> _processReturn(StoreSettings settings) async {
    if (_modalOpen) return;
    _modalOpen = true;
    try {
      final sale = await FindSaleDialog.show(context, settings);
      if (sale == null) return;
      if (!mounted) return;
      final record = await ReturnFormDialog.show(context, sale, settings);
      if (record == null) return;
      if (!mounted) return;
      Toaster.of(context).show(
        'Refunded ${formatCurrency(record.refundAmount, settings)}',
        detail: refundMethodLabel(record.refundMethod),
      );
    } finally {
      _modalOpen = false;
    }
  }

  /// Exchange: take goods back and put the value towards replacements.
  ///
  /// The return is recorded first, so the credit on the till always matches a
  /// refund that actually happened. The cashier then rings the replacement
  /// items normally; the checkout panel shows the credit and asks only for the
  /// difference.
  Future<void> _exchangeItems(StoreSettings settings) async {
    if (_modalOpen) return;
    _modalOpen = true;
    try {
      final sale = await FindSaleDialog.show(context, settings);
      if (sale == null || !mounted) return;
      final result = await ExchangeDialog.show(context, sale, settings);
      if (result == null || !mounted) return;

      ref.read(cartProvider.notifier).applyExchangeCredit(
            result.credit,
            fromSaleId: sale.transactionId,
            returnId: result.returnId,
          );
      Toaster.of(context).show(
        'Exchange credit ${formatCurrency(result.credit, settings)}',
        detail: 'Ring up the replacement items.',
      );
    } finally {
      _modalOpen = false;
    }
  }

  /// Settle (or part-settle) an invoice at the till.
  Future<void> _recordPayment(StoreSettings settings) async {
    if (_modalOpen) return;
    _modalOpen = true;
    try {
      // Collect: who owes, then Receive payment — the web till's section.
      await CollectScreen.show(context, settings);
    } finally {
      _modalOpen = false;
    }
  }
}

/// The height of the till's bar. The cart column gets the rest of the window.
const double tillBarHeight = 64;

/// The till's bar: the shop and its sections on the left, what is happening
/// and what can be done on the right. Whoever is signed in is named inside
/// their menu, not beside it, which leaves room for a long shop name.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.settings,
    required this.userName,
    required this.userEmail,
    required this.userRole,
    required this.canRecordExpenses,
    required this.canPerformReturns,
    required this.loading,
    required this.lastUpdated,
    required this.onHeldSales,
    this.onOpenBills,
    this.onPrintBill,
    this.activeBillLabel,
    this.onTableOrders,
    this.ordersWaiting = 0,
    required this.onRefresh,
    required this.onMenuSelect,
    required this.tillOpen,
    required this.onCashDrawer,
    required this.onCollect,
    required this.onHistory,
  });

  /// Whether a till is open; null while unknown, which shows no warning.
  final bool? tillOpen;
  final VoidCallback onCashDrawer;
  final VoidCallback onCollect;
  final VoidCallback onHistory;

  final StoreSettings settings;
  final String userName;
  final String userEmail;
  final String userRole;
  final bool canRecordExpenses;
  final bool canPerformReturns;
  final bool loading;
  final DateTime? lastUpdated;
  final VoidCallback onHeldSales;

  /// Hospitality only: the bills on the floor. Null for a shop.
  final VoidCallback? onOpenBills;

  /// Print what the bill on the till owes, before any money changes hands.
  /// Null when no bill is on the till.
  final VoidCallback? onPrintBill;

  /// Named in the bar so a cashier can see at a glance which table every
  /// button below now applies to — Charge included.
  final String? activeBillLabel;

  /// Orders customers sent in from their own phones. Null when this shop does
  /// not let them, so there is nothing to look at.
  final VoidCallback? onTableOrders;

  /// How many are waiting. Shown as a count on the button, because an order
  /// nobody notices is a table nobody serves.
  final int ordersWaiting;
  final VoidCallback? onRefresh;
  final ValueChanged<String> onMenuSelect;

  /// Compact "how fresh is this" phrasing for the refresh tooltip.
  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inSeconds < 60) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final who = userName.isNotEmpty ? userName : userEmail;

    return LayoutBuilder(
      builder: (context, box) {
        // The shop's name is the first thing to go: the cashier knows where
        // they are, and the sections and warnings are what they work from.
        final roomy = box.maxWidth >= 1000;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTokens.s4),
          child: Row(
            children: [
              if (roomy) ...[
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(left: AppTokens.s1, right: AppTokens.s4),
                    child: Text(
                      settings.storeName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ),
              ],
              // The till's sections, as on the web till and the phone:
              // Till · Collect · History, then the cash drawer.
              AppPill(label: 'Till', selected: true, onTap: () {}),
              const SizedBox(width: 4),
              AppPill(label: 'Collect', selected: false, onTap: onCollect),
              const SizedBox(width: 4),
              AppPill(label: 'History', selected: false, onTap: onHistory),
              const Spacer(),
              if (activeBillLabel != null)
                Flexible(
                  flex: 2,
                  child: Padding(
                    padding: const EdgeInsets.only(right: AppTokens.s2),
                    child: StatusChip(
                      activeBillLabel!,
                      color: theme.colorScheme.primary,
                      icon: Symbols.table_restaurant_rounded,
                    ),
                  ),
                ),
              if (tillOpen == false)
                FilledButton.tonal(
                  onPressed: onCashDrawer,
                  child: Text(roomy ? 'Till closed · Open' : 'Open till'),
                ),
              const SizedBox(width: AppTokens.s2),
              const SyncStatusPill(),
              // Only renders at all for a shop that files with ZRA.
              const ZraStatusPill(),
              const NotificationsBell(),
              if (onTableOrders != null)
                IconButton(
                  icon: Badge(
                    isLabelVisible: ordersWaiting > 0,
                    backgroundColor: theme.colorScheme.error,
                    label: Text(ordersWaiting > 9 ? '9+' : '$ordersWaiting'),
                    child: const Icon(Symbols.qr_code_scanner_rounded),
                  ),
                  tooltip: ordersWaiting == 0
                      ? 'Table orders'
                      : '$ordersWaiting table order${ordersWaiting == 1 ? '' : 's'} waiting',
                  onPressed: onTableOrders,
                ),
              if (onPrintBill != null)
                IconButton(
                  icon: const Icon(Symbols.print_rounded),
                  tooltip: 'Print the bill',
                  onPressed: onPrintBill,
                ),
              if (onOpenBills != null)
                IconButton(
                  icon: const Icon(Symbols.table_restaurant_rounded),
                  tooltip: 'Open bills',
                  onPressed: onOpenBills,
                )
              else
                IconButton(
                  icon: const Icon(Symbols.pause_circle_rounded),
                  tooltip: 'Held sales',
                  onPressed: onHeldSales,
                ),
              IconButton(
                icon: loading ? const BusyDot(size: 18) : const Icon(Symbols.refresh_rounded),
                tooltip: lastUpdated == null
                    ? 'Refresh products'
                    : 'Refresh products (updated ${_ago(lastUpdated!)})',
                onPressed: onRefresh,
              ),
              const SizedBox(width: AppTokens.s1),
              PopupMenuButton<String>(
                tooltip: 'Account and till options',
                onSelected: onMenuSelect,
                position: PopupMenuPosition.under,
                itemBuilder: (context) => _menu(context, who),
                child: Padding(padding: const EdgeInsets.all(4), child: InitialAvatar(who, radius: 18)),
              ),
            ],
          ),
        );
      },
    );
  }

  /// What is done at a till now and then. Stock, reports, customers and the
  /// user guide are not repeated here: they are in the sidebar beside it.
  List<PopupMenuEntry<String>> _menu(BuildContext context, String who) {
    final theme = Theme.of(context);
    return [
      PopupMenuItem<String>(
        enabled: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(who, style: theme.textTheme.titleSmall),
            if (userRole.isNotEmpty)
              Text(
                userRole.replaceAll('_', ' '),
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
          ],
        ),
      ),
      const PopupMenuDivider(),
      menuItem('drawer', Symbols.point_of_sale_rounded, 'Cash drawer'),
      // `returns:perform` — money back out of the till. Swapping goods is a
      // return plus a sale, so it needs the same permission as a refund.
      if (canPerformReturns) ...[
        menuItem('returns', Symbols.assignment_return_rounded, 'Process return'),
        menuItem('exchange', Symbols.swap_horiz_rounded, 'Exchange items'),
      ],
      // Petty cash out of the till. Sales staff hold `expenses:record`
      // server-side, so this is not an admin-only action.
      if (canRecordExpenses) menuItem('expense', Symbols.receipt_long_rounded, 'Record expense'),
      const PopupMenuDivider(),
      menuItem('receipts', Symbols.receipt_rounded, 'Receipt options'),
      menuItem('printer', Symbols.print_rounded, 'Receipt printer'),
      // Setting table ordering up: printing the codes, the birthday reward,
      // the offers members see. In the menu rather than the bar because it is
      // done once and then left alone.
      menuItem('tablecodes', Symbols.qr_code_2_rounded, 'Table codes & offers'),
      menuItem('diagnostics', Symbols.sync_rounded, 'Sync diagnostics'),
      menuItem('shortcuts', Symbols.keyboard_rounded, 'Keyboard shortcuts'),
      const PopupMenuDivider(),
      menuItem('logout', Symbols.logout_rounded, 'Sign out'),
    ];
  }
}

class _ShortcutsDialog extends StatelessWidget {
  const _ShortcutsDialog();

  @override
  Widget build(BuildContext context) {
    const rows = <List<String>>[
      ['Ctrl + Enter', 'Charge current sale'],
      ['F2 to F5', 'Choose how they are paying'],
      ['Ctrl + H', 'Hold current sale'],
      ['Ctrl + L', 'Clear cart'],
      ['F1', 'Open sync diagnostics'],
      ['Scanner', 'USB/Bluetooth scanners that emit Enter-terminated keystrokes work everywhere except inside text fields'],
    ];
    return AlertDialog(
      title: const Text('Keyboard shortcuts'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: rows.map((r) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 130,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        r[0],
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(r[1])),
                ],
              ),
            );
          }).toList(),
        ),
      ),
      actions: [
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Got it')),
      ],
    );
  }
}


/// Menu section tabs above the product grid.
///
/// A horizontal strip rather than a dropdown: a waiter moves between Starters
/// and Drinks constantly, and a dropdown costs two taps every time. It scrolls
/// sideways instead of wrapping, so a long menu does not push the grid off the
/// bottom of the screen.
class _MenuSections extends StatelessWidget {
  const _MenuSections({
    required this.sections,
    required this.active,
    required this.onPick,
  });

  final List<Category> sections;
  final String? active;
  final ValueChanged<String?> onPick;

  @override
  Widget build(BuildContext context) {
    if (sections.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppTokens.s4, AppTokens.s3, AppTokens.s4, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FilterPills<String?>(
          options: {null: 'All', for (final s in sections) s.id: s.name},
          value: active,
          onChanged: onPick,
        ),
      ),
    );
  }
}

/// Thrown when an over-limit action needed a manager and did not get one.
///
/// A sentinel rather than a message, because nothing is shown for it: the
/// cashier has just dismissed the dialog that explained the situation, and a
/// toast repeating it tells them nothing they did not decide a second ago.
class _OverrideDeclined implements Exception {
  const _OverrideDeclined();
}
