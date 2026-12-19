import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../data/api/api_client.dart';
import '../../core/bill_escpos.dart';
import '../../core/tax/tax_engine.dart';
import '../../core/receipt_printer.dart';
import '../../core/app_prefs.dart';
import '../../core/branding.dart';
import '../../core/phone.dart';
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
import '../help/user_guide_screen.dart';
import '../dashboard/scorecard_screen.dart';
import '../inventory/inventory_screen.dart';
import '../notifications/notifications_bell.dart';
import '../notifications/notifications_controller.dart';
import 'barcode_matching.dart';
import 'cart_controller.dart';
import 'pos_data_controller.dart';
import 'widgets/barcode_listener.dart';
import 'widgets/cart_sidebar.dart';
import 'widgets/diagnostics_dialog.dart';
import 'widgets/exchange_dialog.dart';
import 'widgets/held_sales_dialog.dart';
import 'widgets/manager_override_dialog.dart';
import 'widgets/open_tabs_dialog.dart';
import 'widgets/product_grid.dart';
import '../sales/sales_history_screen.dart';
import 'widgets/record_expense_dialog.dart';
import 'widgets/receipt_dialog.dart';
import 'widgets/record_payment_dialog.dart';
import 'widgets/printer_settings_dialog.dart';
import 'widgets/receipt_options_dialog.dart';
import 'widgets/return_dialogs.dart';
import 'widgets/stock_alert_dialogs.dart';
import 'widgets/table_codes_dialog.dart';
import 'widgets/table_orders_dialog.dart';
import 'widgets/sync_status_pill.dart';
import 'widgets/zra_status_pill.dart';
import '../../shared/tap_guard.dart';

class PosScreen extends ConsumerStatefulWidget {
  const PosScreen({super.key});

  @override
  ConsumerState<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends ConsumerState<PosScreen> {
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          width: 420,
          duration: const Duration(seconds: 5),
          content: Text(
            n.message.isEmpty ? n.title : '${n.title} — ${n.message}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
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
            preferredSize: const Size.fromHeight(72),
            child: _TopBar(
              settings: settings,
              userName: auth.session?.user.name ?? '',
              userEmail: auth.session?.user.email ?? '',
              userRole: auth.session?.user.role ?? '',
              canRecordExpenses: auth.session?.user.canRecordExpenses ?? false,
              canViewInventory: auth.session?.user.canViewInventory ?? false,
              canPerformReturns: auth.session?.user.canPerformReturns ?? false,
              // Their own till figures. Offered only to roles that have no
              // other figures screen: an owner reads the shop's dashboard in
              // the web app, and the scorecard endpoint grants an admin no
              // cards anyway, so the item would open an empty page for them.
              canSeeOwnFigures:
                  !(auth.session?.user.canReadDashboard ?? true),
              // The spinner reflects any fetch in flight; only the very first
              // load (no cached data yet) blocks the catalog area itself.
              loading: data.loading || data.refreshing,
              lastUpdated: data.lastUpdated,
              onHeldSales: () => _withModal(() => showDialog(
                    context: context,
                    builder: (_) => const HeldSalesDialog(),
                  )),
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
              onMenuSelect: (v) {
                switch (v) {
                  case 'logout':
                    ref.read(cartProvider.notifier).clear();
                    ref.read(authStateProvider.notifier).logout();
                  case 'inventory':
                    _withModal(() => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const InventoryScreen()),
                        ));
                  case 'history':
                    _withModal(() => SalesHistoryScreen.show(context));
                  case 'scorecard':
                    ref.read(usageBeaconProvider).opened('reports');
                    _withModal(() => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const ScorecardScreen(),
                          ),
                        ));
                  case 'returns':
                    _processReturn(settings);
                  case 'exchange':
                    _exchangeItems(settings);
                  case 'payment':
                    _recordPayment(settings);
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
                  case 'guide':
                    _withModal(() => UserGuideScreen.show(context));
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
                          padding: const EdgeInsets.fromLTRB(AppTokens.s4, AppTokens.s4, AppTokens.s4, 0),
                          child: _SearchBar(
                            controller: _searchCtrl,
                            focusNode: _searchFocus,
                            onChanged: (v) => _query.value = v,
                            onSubmitted: (_) => _addFromSearch(sellable, query),
                            onClear: () {
                              _searchCtrl.clear();
                              _query.value = '';
                            },
                            resultCount: query.trim().isEmpty ? null : filtered.length,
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
                            child: _ErrorState(
                              error: data.error!,
                              onRetry: () => ref.read(posDataProvider.notifier).initialize(),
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
                  decoration: BoxDecoration(
                    border: Border(left: BorderSide(color: scheme.outlineVariant)),
                    color: scheme.surfaceContainerLowest,
                  ),
                  child: CartSidebar(
                    settings: settings,
                    customers: data.customers,
                    busy: _processing,
                    cashFocusNode: _cashFocus,
                    onHold: _holdCurrentSale,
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
        if (ref.read(cartProvider).items.isNotEmpty && !_processing) {
          _charge(settings);
        }
      },
      const SingleActivator(LogicalKeyboardKey.keyH, control: true): () {
        if (ref.read(cartProvider).items.isNotEmpty) _holdCurrentSale();
      },
      const SingleActivator(LogicalKeyboardKey.keyL, control: true): () {
        // Anything taken off the queue into this cart goes back on it: the
        // table is still waiting to be served by somebody.
        _releaseCartOrders();
        ref.read(cartProvider.notifier).clear();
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(matches.isEmpty
              ? 'No product matches “$q”'
              : '${matches.length} matches — keep typing, or tap one'),
          duration: const Duration(milliseconds: 1400),
        ),
      );
      return;
    }

    _addProduct(pick);
    // Clear for the next item, mirroring what a scan does.
    _searchCtrl.clear();
    _query.value = '';
  }

  void _addProduct(Product product) {
    final settings = ref.read(posDataProvider).settings ?? StoreSettings();
    final err = ref.read(cartProvider.notifier).addProduct(product);
    if (err == 'Out of stock') {
      _withModal(() => OutOfStockDialog.show(context, product, settings));
      return;
    }
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${product.name}: $err'), duration: const Duration(seconds: 2)),
      );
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
    if (product == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No product for code "$trimmed"'), duration: const Duration(seconds: 2)),
      );
      return;
    }
    _addProduct(product);
  }

  void _attachCard(String number) {
    if (number.isEmpty) {
      _say('That card could not be read. Key the number in instead.');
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
    final cartJson = jsonEncode(cart.items.map((e) => e.toJson()).toList());
    ref.read(cartProvider.notifier).clear();
    _releaseCartOrders();
    await ref.read(appDatabaseProvider).addHeldSale(cartJson);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sale held'), duration: Duration(seconds: 1)),
      );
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
      _say('Nothing to put on a bill yet.');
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

    final lines = [
      for (final i in cart.items) {'productId': i.productId, 'quantity': i.quantity},
    ];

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
      _say(e.message);
    } catch (_) {
      // Bills are shared, so they are online only — say which it is rather
      // than letting the waiter think the order was saved.
      _say('No connection — the order was not saved to a bill.');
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
      _say('Finish or clear the current sale first.');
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
      await ref.read(tabsRepositoryProvider).claim(tab.id);
      return true;
    } on ApiException catch (e) {
      _say(e.message);
      return false;
    } catch (_) {
      _say('No connection — a shared bill cannot be settled offline.');
      return false;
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
    // at. The bill is deliberately left on the till so it is not forgotten.
    _say('Paid, but ${tab.label} still shows as open. Settle it against sale $saleId.',
        seconds: 10);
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
          '${order.tableLabel} — added to the '
          '${settings.billNoun.toLowerCase()}. Open bills to take payment.',
        );
        return true;
      }

      // Into the cart: the lines at the prices the customer was shown, their
      // membership so the sale earns them their points, and the reward they
      // were promised as the sale's discount.
      _loadOrderIntoCart(taken.order);
      _cartOrderIds.add(taken.order.id);
      _say('${order.tableLabel} is on the till. Take payment to finish it.');
      return true;
    } on ApiException catch (e) {
      _say(e.message);
      return false;
    } catch (_) {
      _say('No connection — table orders are shared, so they need one.');
      return false;
    }
  }

  void _loadOrderIntoCart(CustomerOrder order) {
    final products = ref.read(posDataProvider).products;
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
          'Paid, but a table order still shows as waiting. '
          'Settle it against sale $saleId.',
          seconds: 10,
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
      _say(e.message);
    } catch (e) {
      _say('Could not print the bill: $e');
    } finally {
      _printingBill = false;
    }
  }

  void _say(String message, {int seconds = 2}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: Duration(seconds: seconds)),
    );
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
      final payments = <Payment>[
        if (totals.exchangeCredit > 0)
          Payment(
            id: '${DateTime.now().millisecondsSinceEpoch}-x',
            date: DateTime.now().toUtc().toIso8601String(),
            amount: totals.exchangeCredit,
            method: 'Exchange credit',
            reference: cart.exchangeSaleId,
          ),
        if (totals.total > 0)
          Payment(
            id: DateTime.now().millisecondsSinceEpoch.toString(),
            date: DateTime.now().toUtc().toIso8601String(),
            amount: totals.total,
            method: cart.paymentMethod!,
          ),
      ];

      // The sale is worth the GOODS, not just the cash difference. Recording
      // only the difference would net revenue down twice — once by the return's
      // refund, again by a shrunken sale — and the exchange would look like the
      // shop gave the stock away.
      final saleValue = totals.total + totals.exchangeCredit;

      final salesRepo = ref.read(salesRepositoryProvider);
      final sale = salesRepo.buildSale(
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

      await salesRepo.finalizeSale(sale);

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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Sale failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  /// Complete the sale as an INVOICE: goods leave now, the customer settles
  /// later. The sale is banked unpaid, the amount lands on the customer's
  /// account (the server adds it to `account_balance`), and terms run 30 days
  /// from today — matching the web POS's "Create Invoice".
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

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Charge to account?'),
        content: Text(
          '${formatCurrency(totals.total, settings)} will be added to '
          '${cart.customer!.name}\'s account, due in 30 days. '
          'No payment is being taken now.',
        ),
        actions: [
          TextButton(onPressed: () => popOnce(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => popOnce(ctx, true), child: const Text('Charge to account')),
        ],
      ),
    );
    // Cancel, Escape, or a tap outside all mean the same thing: don't invoice.
    if (confirmed != true || !mounted) return false;

    setState(() => _processing = true);
    try {
      // An invoiced sale is discounted the same way a paid one is, so it needs
      // the same approval — and the server refuses it identically.
      final overrideId = await _approvalForDiscount(settings);

      final salesRepo = ref.read(salesRepositoryProvider);
      final sale = salesRepo.buildSale(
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
        dueDate: DateTime.now().toUtc().add(const Duration(days: 30)).toIso8601String(),
        payments: const [],
        overrideId: overrideId,
      );

      await salesRepo.finalizeSale(sale);
      unawaited(ref.read(syncEngineProvider).drain());
      // Goods have left, so the order is fulfilled — whether the money comes
      // now or in thirty days.
      await _markOrdersSold(sale.transactionId);

      ref.read(cartProvider.notifier).clear();
      _searchCtrl.clear();
      _query.value = '';

      if (!mounted) return true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Invoiced ${formatCurrency(totals.total, settings)} to ${sale.customerName}',
          ),
        ),
      );
      await _finishReceipt(sale, settings);
      // The sale is on the books either way — the receipt step is after the
      // fact and must not read as a failure.
      return true;
    } on _OverrideDeclined {
      // See _charge: the cashier has just declined to get an approval, and the
      // basket is untouched.
      return false;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Invoice failed: $e')),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  /// What happens once the sale is banked, per the till's own preference
  /// ([AppPrefs.receiptMode]). A counter that never prints shouldn't have to
  /// dismiss a dialog on every customer.
  Future<void> _finishReceipt(Sale sale, StoreSettings settings) async {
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
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(e is PrintFailure ? e.message : 'Could not print the receipt'),
              action: SnackBarAction(label: 'Show', onPressed: openDialog),
            ),
          );
        }
      case ReceiptMode.skip:
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sale complete · ${formatCurrency(sale.total, settings)}'),
            duration: const Duration(milliseconds: 1600),
            action: SnackBarAction(label: 'Receipt', onPressed: openDialog),
          ),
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Refund processed: \$${record.refundAmount.toStringAsFixed(2)} via ${record.refundMethod}',
          ),
          duration: const Duration(seconds: 3),
        ),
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Exchange credit ${formatCurrency(result.credit, settings)} — ring up the replacement items',
          ),
          duration: const Duration(seconds: 4),
        ),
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
      final taken = await RecordPaymentDialog.show(context, settings);
      if (taken != true || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Payment recorded')),
      );
    } finally {
      _modalOpen = false;
    }
  }
}

/// Top app bar: store identity on the left, sync status + actions + the user
/// menu on the right.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.settings,
    required this.userName,
    required this.userEmail,
    required this.userRole,
    required this.canRecordExpenses,
    required this.canViewInventory,
    required this.canPerformReturns,
    required this.canSeeOwnFigures,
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
  });

  final StoreSettings settings;
  final String userName;
  final String userEmail;
  final String userRole;
  final bool canRecordExpenses;
  final bool canViewInventory;
  final bool canPerformReturns;
  final bool canSeeOwnFigures;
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
    final scheme = Theme.of(context).colorScheme;
    final initials = _initials(userName.isNotEmpty ? userName : userEmail);

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: AppTokens.s4),
      child: Row(
        children: [
          const SalePilotLogo.icon(size: 40),
          const SizedBox(width: AppTokens.s3),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                settings.storeName,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, letterSpacing: -0.2),
              ),
              Text(
                'Till',
                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const Spacer(),
          const SyncStatusPill(),
          const SizedBox(width: AppTokens.s2),
          // Only renders at all for a shop that files with ZRA.
          const ZraStatusPill(),
          const NotificationsBell(),
          if (activeBillLabel != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              ),
              child: Row(
                children: [
                  Icon(Icons.table_restaurant, size: 16, color: scheme.primary),
                  const SizedBox(width: 6),
                  Text(
                    activeBillLabel!,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: scheme.primary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppTokens.s1),
          ],
          if (onTableOrders != null)
            Stack(
              clipBehavior: Clip.none,
              children: [
                IconButton(
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  tooltip: ordersWaiting == 0
                      ? 'Table orders'
                      : '$ordersWaiting table order${ordersWaiting == 1 ? '' : 's'} waiting',
                  onPressed: onTableOrders,
                ),
                if (ordersWaiting > 0)
                  Positioned(
                    right: 2,
                    top: 2,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppTokens.brandSecondary,
                          borderRadius: BorderRadius.circular(AppTokens.radiusXl),
                        ),
                        child: Text(
                          ordersWaiting > 9 ? '9+' : '$ordersWaiting',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          if (onPrintBill != null)
            IconButton(
              icon: const Icon(Icons.print_outlined),
              tooltip: 'Print the bill',
              onPressed: onPrintBill,
            ),
          if (onOpenBills != null)
            IconButton(
              icon: const Icon(Icons.table_restaurant_outlined),
              tooltip: 'Open bills',
              onPressed: onOpenBills,
            )
          else
            IconButton(
              icon: const Icon(Icons.pause_circle_outline),
              tooltip: 'Held sales',
              onPressed: onHeldSales,
            ),
          IconButton(
            icon: loading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            tooltip: lastUpdated == null
                ? 'Refresh catalog'
                : 'Refresh catalog — updated ${_ago(lastUpdated!)}',
            onPressed: onRefresh,
          ),
          const SizedBox(width: AppTokens.s2),
          PopupMenuButton<String>(
            tooltip: 'Account',
            onSelected: onMenuSelect,
            offset: const Offset(0, 48),
            itemBuilder: (context) => [
              // `inventory:read` — staff see stock levels here but cannot
              // change them (the screen itself hides its write actions).
              if (canViewInventory) ...[
                const PopupMenuItem(
                  value: 'inventory',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.inventory_2_outlined),
                    title: Text('Stock'),
                  ),
                ),
                const PopupMenuDivider(),
              ],
              // Recent sales and their receipts. Anyone who can ring a sale can
              // hand over a second copy of one — it is the same counter job.
              const PopupMenuItem(
                value: 'history',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.history_rounded),
                  title: Text('Sales history'),
                ),
              ),
              const PopupMenuDivider(),
              // A cashier's own takings, baskets and payment mix, from the
              // server. Nothing on this computer is added up to produce it:
              // this terminal knows its own sales, not the ones rung up on
              // the web till or another counter.
              if (canSeeOwnFigures) ...[
                const PopupMenuItem(
                  value: 'scorecard',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.insights_rounded),
                    title: Text('My figures'),
                  ),
                ),
                const PopupMenuDivider(),
              ],
              // `returns:perform` — money back out of the till.
              if (canPerformReturns) ...[
                const PopupMenuItem(
                  value: 'returns',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.assignment_return_outlined),
                    title: Text('Process return'),
                  ),
                ),
                // Swapping goods is a return plus a sale, so it needs the same
                // permission as a refund.
                const PopupMenuItem(
                  value: 'exchange',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.swap_horiz_rounded),
                    title: Text('Exchange items'),
                  ),
                ),
              ],
              // Settling an invoice is taking money in — the same right as
              // ringing a sale.
              const PopupMenuItem(
                value: 'payment',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.price_check_rounded),
                  title: Text('Record payment'),
                ),
              ),
              // Petty cash out of the till. Sales staff hold `expenses:record`
              // server-side, so this is not an admin-only action.
              if (canRecordExpenses)
                const PopupMenuItem(
                  value: 'expense',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.receipt_long_outlined),
                    title: Text('Record expense'),
                  ),
                ),
              const PopupMenuItem(
                value: 'receipts',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.receipt_long_outlined),
                  title: Text('Receipt options'),
                ),
              ),
              const PopupMenuItem(
                value: 'printer',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.print_outlined),
                  title: Text('Receipt printer'),
                ),
              ),
              // Setting table ordering up: printing the codes, the birthday
              // reward, the offers members see. In the menu rather than the
              // bar because it is done once and then left alone.
              const PopupMenuItem(
                value: 'tablecodes',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.qr_code_2),
                  title: Text('Table codes & offers'),
                ),
              ),
              const PopupMenuItem(
                value: 'diagnostics',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.sync_alt),
                  title: Text('Sync diagnostics'),
                ),
              ),
              const PopupMenuItem(
                value: 'shortcuts',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.keyboard_outlined),
                  title: Text('Keyboard shortcuts'),
                ),
              ),
              // How to use the till, in plain language. Written once in the web
              // repo and compiled into this app, so it can never describe a
              // button that was renamed there and not here.
              const PopupMenuItem(
                value: 'guide',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.menu_book_outlined),
                  title: Text('User guide'),
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'logout',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.logout),
                  title: Text('Sign out'),
                ),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: scheme.primary,
                    child: Text(
                      initials,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: AppTokens.s2),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        userName.isNotEmpty ? userName : userEmail,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                      if (userRole.isNotEmpty)
                        Text(
                          userRole,
                          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                        ),
                    ],
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.expand_more, size: 18, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _initials(String source) {
    final parts = source.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.characters.first.toUpperCase();
    return (parts.first.characters.first + parts.last.characters.first).toUpperCase();
  }
}

/// Catalog search field with an inline clear button and an optional result count.
class _SearchBar extends StatelessWidget {
  const _SearchBar({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
    required this.resultCount,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;

  /// Enter adds the matched product — see `_addFromSearch`.
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final int? resultCount;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Search products by name, SKU or barcode…',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: controller.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      tooltip: 'Clear',
                      onPressed: onClear,
                    ),
            ),
          ),
        ),
        if (resultCount != null) ...[
          const SizedBox(width: AppTokens.s3),
          Text(
            resultCount == 1 ? '1 result' : '$resultCount results',
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ],
    );
  }
}

/// Full-panel error state shown when the catalog fails to load with no cache.
class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.error, required this.onRetry});

  final String error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.s8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.cloud_off_outlined, size: 40, color: scheme.onErrorContainer),
            ),
            const SizedBox(height: AppTokens.s4),
            Text(
              "Couldn't load products",
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: AppTokens.s1),
            Text(
              error,
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13, height: 1.5),
            ),
            const SizedBox(height: AppTokens.s5),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShortcutsDialog extends StatelessWidget {
  const _ShortcutsDialog();

  @override
  Widget build(BuildContext context) {
    const rows = <List<String>>[
      ['Ctrl + Enter', 'Charge current sale'],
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
                        style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w600),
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
    final scheme = Theme.of(context).colorScheme;

    Widget chip(String label, String? id) {
      final selected = active == id;
      return Padding(
        padding: const EdgeInsets.only(right: AppTokens.s2),
        child: InkWell(
          onTap: () => onPick(id),
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          child: Container(
            // 44 high so it is a comfortable target on a touch till.
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: AppTokens.s4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? scheme.primary : scheme.surface,
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: selected ? scheme.onPrimary : scheme.onSurface,
                fontWeight: FontWeight.w700,
                fontSize: 14,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(AppTokens.s4, AppTokens.s3, AppTokens.s4, 0),
      child: SizedBox(
        height: 44,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            chip('All', null),
            for (final s in sections) chip(s.name, s.id),
          ],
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
