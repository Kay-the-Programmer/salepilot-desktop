import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:salepilot_desktop/app_providers.dart';
import 'package:salepilot_desktop/core/app_prefs.dart';
import 'package:salepilot_desktop/core/theme.dart';
import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/models/customer.dart';
import 'package:salepilot_desktop/data/models/owing.dart';
import 'package:salepilot_desktop/data/models/product.dart';
import 'package:salepilot_desktop/data/models/sale.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';
import 'package:salepilot_desktop/data/models/user.dart';
import 'package:salepilot_desktop/data/repositories/auth_repository.dart';
import 'package:salepilot_desktop/data/repositories/sales_repository.dart';
import 'package:salepilot_desktop/features/auth/auth_controller.dart';
import 'package:salepilot_desktop/features/auth/login_screen.dart';
import 'package:salepilot_desktop/features/auth/register_screen.dart';
import 'package:salepilot_desktop/features/auth/store_setup_screen.dart';
import 'package:salepilot_desktop/features/customers/collect_screen.dart';
import 'package:salepilot_desktop/features/customers/customers_screen.dart';
import 'package:salepilot_desktop/features/customers/receive_payment_dialog.dart';
import 'package:salepilot_desktop/features/dashboard/dashboard_controller.dart';
import 'package:salepilot_desktop/features/dashboard/dashboard_screen.dart';
import 'package:salepilot_desktop/features/dashboard/scorecard_screen.dart';
import 'package:salepilot_desktop/features/help/user_guide_screen.dart';
import 'package:salepilot_desktop/core/stock/product_checks.dart';
import 'package:salepilot_desktop/features/inventory/checks/stock_sheets.dart';
import 'package:salepilot_desktop/features/inventory/checks/till_stock_desk.dart';
import 'package:salepilot_desktop/features/inventory/inventory_controller.dart';
import 'package:salepilot_desktop/features/inventory/inventory_screen.dart';
import 'package:salepilot_desktop/features/inventory/stock_take_screen.dart';
import 'package:salepilot_desktop/features/inventory/widgets/category_picker_dialog.dart';
import 'package:salepilot_desktop/features/inventory/widgets/product_create_dialog.dart';
import 'package:salepilot_desktop/features/inventory/widgets/product_edit_dialog.dart';
import 'package:salepilot_desktop/features/inventory/widgets/product_picker_dialog.dart';
import 'package:salepilot_desktop/features/inventory/widgets/stock_activity_dialog.dart';
import 'package:salepilot_desktop/features/pos/cart_controller.dart';
import 'package:salepilot_desktop/features/pos/pos_data_controller.dart';
import 'package:salepilot_desktop/features/pos/widgets/cash_drawer_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/customer_capture_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/diagnostics_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/due_date_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/exchange_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/held_sales_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/open_tabs_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/printer_settings_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/receipt_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/receipt_options_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/record_expense_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/return_dialogs.dart';
import 'package:salepilot_desktop/features/pos/widgets/stock_alert_dialogs.dart';
import 'package:salepilot_desktop/features/pos/widgets/table_codes_dialog.dart';
import 'package:salepilot_desktop/features/pos/widgets/table_orders_dialog.dart';
import 'package:salepilot_desktop/features/reports/reports_screen.dart';
import 'package:salepilot_desktop/features/sales/sales_history_screen.dart';
import 'package:salepilot_desktop/features/settings/till_settings_screen.dart';
import 'package:salepilot_desktop/features/shell/app_shell.dart';
import 'package:salepilot_desktop/features/subscription/subscription_gate.dart';

/// Every screen and dialog, drawn with a shop's worth of data in the app's own
/// typeface, at the window sizes a till runs at. A row that does not fit fails
/// here rather than as yellow-and-black stripes at somebody's counter.
///
/// To look at them as well, name a folder and each is saved there as a PNG:
///
///     $env:SHOTS = 'C:\shots'; flutter test test/screens_layout_test.dart
///
/// `SHOTS_DARK=1` draws them in the dark theme.
final _shots = Platform.environment['SHOTS'];
final _dark = Platform.environment['SHOTS_DARK'] == '1';

final _settings = StoreSettings(
  storeName: "B'cam Wholesale & Retail",
  currencyCode: 'ZMW',
  currencySymbol: 'K',
  taxRate: 16,
  taxName: 'VAT',
  pricesIncludeTax: true,
  wholesaleEnabled: true,
  lowStockThreshold: 5,
  receiptFooter: 'Thank you, come again',
  paymentMethods: const [
    PaymentMethod(id: 'cash', name: 'Cash'),
    PaymentMethod(id: 'momo', name: 'Mobile Money'),
    PaymentMethod(id: 'card', name: 'Card'),
    PaymentMethod(id: 'bank', name: 'Bank Transfer'),
  ],
);

Product _p(int i, String name, double price, double stock, {bool counted = true, String status = 'active'}) => Product(
      id: 'p$i',
      name: name,
      sku: 'SKU-${1000 + i}',
      barcode: '60012400${10000 + i}',
      price: price,
      costPrice: price * 0.7,
      stock: stock,
      status: status,
      brand: 'Trade Kings',
      reorderPoint: 6,
      trackStock: counted,
    );

final _products = [
  _p(1, 'Mealie Meal Breakfast 25kg', 285, 42),
  _p(2, 'Cooking Oil 2L', 89.9, 4),
  _p(3, 'Sugar 1kg', 34.5, 120),
  _p(4, 'Boom Washing Paste 400g', 18, 0),
  _p(5, 'Coca-Cola 500ml', 12, 64),
  _p(6, 'Fresh Bread', 20, 14),
  _p(7, 'Beef Stew & Nshima', 95, 0, counted: false),
  _p(8, 'Rice Long Grain 5kg, Mongu Premium Selection', 1249.99, 3),
  _p(9, 'Eggs Tray of 30', 75, 22),
  _p(10, 'Milk Full Cream 1L', 28, 31),
];

final _customers = [
  Customer(id: 'c1', name: 'Mwansa Banda', phone: '0977123456', accountBalance: 1450.5, storeCredit: 40),
  Customer(id: 'c2', name: 'Chileshe General Dealers', phone: '0966000111', isWholesale: true),
  Customer(id: 'c3', name: 'Ruth Phiri'),
];

CartItem _line(Product p, double q) =>
    CartItem(productId: p.id, name: p.name, sku: p.sku, price: p.price, quantity: q, stock: p.stock);

String _ago(Duration d) => DateTime.now().subtract(d).toUtc().toIso8601String();

final _sales = [
  Sale(
    transactionId: 'SALE-1787044297768-i5f0wxz',
    timestamp: _ago(const Duration(minutes: 12)),
    cart: [_line(_products[1], 1), _line(_products[2], 2)],
    subtotal: 158.9,
    tax: 21.9,
    discount: 0,
    total: 158.9,
    amountPaid: 158.9,
    paymentStatus: 'paid',
    customerName: 'Mwansa Banda',
    attendedBy: 'Mary',
    payments: [Payment(id: 'x', date: _ago(const Duration(minutes: 12)), amount: 158.9, method: 'Cash')],
  ),
  Sale(
    transactionId: 'SALE-1787044297000-q7zk4mp',
    timestamp: _ago(const Duration(days: 1)),
    cart: [_line(_products[0], 5)],
    subtotal: 1425,
    tax: 0,
    discount: 0,
    total: 1425,
    amountPaid: 0,
    paymentStatus: 'unpaid',
    customerName: 'Chileshe General Dealers',
  ),
];

final _owing = {
  'today': '2026-12-26',
  'remindersOn': true,
  'customers': [
    {
      'customerId': 'c1', 'name': 'Mwansa Banda', 'phone': '0977123456', 'owed': 1450.5, 'dueOn': '2026-12-20',
      'invoices': [
        {'saleId': 'S-1', 'soldAt': '2026-12-01', 'dueOn': '2026-12-20', 'total': 1000, 'owed': 1000},
        {'saleId': 'S-2', 'soldAt': '2026-12-10', 'dueOn': '2026-12-30', 'total': 450.5, 'owed': 450.5},
      ],
    },
    {
      'customerId': 'c2', 'name': 'Chileshe General Dealers', 'phone': '', 'owed': 300, 'dueOn': '2027-01-04',
      'invoices': [
        {'saleId': 'S-3', 'soldAt': '2026-12-10', 'dueOn': '2027-01-04', 'total': 300, 'owed': 300},
      ],
    },
  ],
};

final _order = {
  'id': 'cord-1', 'storeId': 's1', 'codeId': 'q1', 'tableLabel': 'Table 4', 'status': 'pending',
  'note': 'No ice please',
  'items': [
    {'id': 'i1', 'productId': 'p5', 'name': 'Coca-Cola 500ml', 'price': 12, 'quantity': 4, 'trackStock': true},
    {'id': 'i2', 'productId': 'p7', 'name': 'Beef Stew & Nshima', 'price': 95, 'quantity': 1, 'trackStock': false, 'note': 'well done'},
  ],
  'itemCount': 5, 'menuTotal': 143, 'offerDiscount': 14.3, 'estimatedTotal': 128.7,
  'offerLabel': 'Birthday 10% off', 'offerDiscountPercent': 10, 'customerName': 'Ruth Phiri',
  'placedAt': _ago(const Duration(minutes: 3)),
};

/// Answers from fixtures; anything not listed is an empty reply.
class _FakeApi extends ApiClient {
  _FakeApi() : super(baseUrl: 'http://x', tokenProvider: () async => null);

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path == '/customers/owing') return _owing;
    if (path == '/cash-sessions/current') {
      return {
        'id': 'cs1', 'status': 'open', 'openingFloat': 200, 'openedAt': _ago(const Duration(hours: 5)),
        'cashSales': 1830, 'expectedCash': 1980, 'salesCount': 23, 'salesTotal': 3210,
        'tenders': [
          {'method': 'Cash', 'amount': 1830, 'count': 15},
          {'method': 'Mobile Money', 'amount': 1380, 'count': 8},
        ],
        'movements': [
          {'id': 'm1', 'type': 'pay_out', 'amount': 50, 'reason': 'Ice', 'createdAt': _ago(const Duration(hours: 1))},
        ],
      };
    }
    if (path == '/reports/dashboard') {
      return {
        'sales': {
          'totalRevenue': 48210.75, 'totalProfit': 9120.4, 'totalOperatingExpenses': 2100, 'totalTransactions': 312,
          'avgSaleValue': 154.52, 'grossMargin': 23.4, 'netMargin': 18.9,
          'topProductsByRevenue': [
            for (final p in _products) {'name': p.name, 'quantity': 14, 'revenue': p.price * 14},
          ],
        },
        'cashflow': {'totalInflow': 45000, 'totalOutflow': 21000},
      };
    }
    if (path == '/reports/scorecard') {
      return {
        'startDate': '2026-12-26', 'endDate': '2026-12-26',
        'cards': [
          'my_sales', 'my_transactions', 'my_basket', 'my_top_items', 'my_payment_mix', 'my_credit_given',
          'my_returns', 'my_trend', 'store_takings', 'low_stock',
        ],
        'metrics': {
          'mySales': {'revenue': 1130.5},
          'myTransactions': {'transactions': 14, 'units': 41},
          'myBasket': {'averageBasket': 80.75},
          'myTopItems': [{'name': 'Sugar 1kg', 'units': 9, 'revenue': 310.5}],
          'myPaymentMix': [{'method': 'Cash', 'amount': 700, 'count': 9}, {'method': 'Card', 'amount': 430.5, 'count': 5}],
          'myCreditGiven': {'sales': 1, 'outstanding': 120},
          'myReturns': {'returns': 1, 'refunded': 20},
          'myTrend': {'revenue': 1130.5, 'previousRevenue': 980, 'transactions': 14, 'previousTransactions': 12},
          'storeTakings': {'revenue': 2325, 'transactions': 25},
          'lowStock': {'count': 2, 'outOfStock': 1, 'items': [{'name': 'Cooking Oil 2L', 'stock': 4, 'threshold': 6}]},
        },
      };
    }
    if (path.contains('/qr-ordering/orders')) return [_order];
    if (path == '/qr-ordering/codes') {
      return {
        'codes': [
          {'id': 'q1', 'label': 'Table 1', 'url': 'https://x/t/AB12', 'active': true, 'scanCount': 14},
          {'id': 'q2', 'label': 'Table 2', 'url': 'https://x/t/AB13', 'active': true},
          {'id': 'q3', 'label': 'Garden', 'url': 'https://x/t/AB14', 'active': false},
        ],
        'settings': {'enabled': true},
      };
    }
    if (path == '/hospitality/tabs') {
      return [
        {'id': 't1', 'label': 'Table 4', 'openedAt': _ago(const Duration(hours: 1)), 'openedByName': 'Mary', 'itemCount': 5, 'subtotal': 143},
        {'id': 't2', 'label': 'Bar 1', 'status': 'settling', 'openedAt': _ago(const Duration(minutes: 9)), 'itemCount': 1, 'subtotal': 12},
      ];
    }
    if (path == '/expenses/accounts') {
      return {
        'expenseAccounts': [{'id': 'e1', 'number': '6100', 'name': 'Transport'}],
        'paymentAccounts': [{'id': 'a1', 'number': '1000', 'name': 'Cash', 'subType': 'cash'}],
      };
    }
    return const <dynamic>[];
  }

  @override
  Future<dynamic> post(String path, {Object? body, Map<String, String>? headers}) async => {};
  @override
  Future<dynamic> put(String path, {Object? body, Map<String, String>? headers}) async => {};
  @override
  Future<dynamic> patch(String path, {Object? body, Map<String, String>? headers}) async => {};
  @override
  Future<dynamic> delete(String path, {Object? body, Map<String, String>? headers}) async => {};
}

class _Auth extends AuthController {
  _Auth(super.repo, String? role) {
    if (role == null) return;
    state = AuthState(
      session: AuthSession(
        user: AppUser(
          id: 'u1',
          name: 'Mary Tembo',
          email: 'mary@example.com',
          role: role,
          currentStoreId: 's1',
          subscriptionStatus: 'active',
          subscriptionEndsAt: '2099-01-01T00:00:00Z',
        ),
        token: 't',
      ),
    );
  }
}

class _Pos extends PosDataController {
  _Pos(super.ref) {
    state = PosDataState(
      loading: false,
      products: _products,
      customers: _customers,
      settings: _settings,
      lastUpdated: DateTime.now(),
    );
  }

  @override
  Future<void> initialize() async {}
  @override
  Future<void> refresh() async {}
}

DashboardStats _stats() => DashboardStats(
      range: DashboardRange.week,
      revenue: 48210.75,
      profit: 9120.4,
      taxTotal: 6650,
      discountTotal: 320,
      count: 312,
      previousRevenue: 41000,
      series: [
        for (final (i, v) in const [5200.0, 6100.0, 4300.0, 7900.0, 8800.0, 9400.0, 6510.0].indexed)
          SeriesPoint(
            date: DateTime(2026, 12, 20 + i),
            revenue: v,
            count: 40,
            label: const ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'][i],
          ),
      ],
      topProducts: [
        for (final p in _products.take(5))
          ProductSales(productId: p.id, name: p.name, quantitySold: 14, revenue: p.price * 14),
      ],
      recentSales: const [],
      lowStockCount: 2,
      outOfStockCount: 1,
      totalProducts: 10,
      totalInventoryValue: 28100,
      storeWide: true,
    );

/// What the till's own database holds after a morning's trade.
Future<void> _seed(AppDatabase db, {required bool counting}) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  await db.upsertProducts([
    for (final p in _products)
      ProductsCompanion.insert(
        id: p.id,
        name: p.name,
        sku: p.sku,
        barcode: Value(p.barcode),
        price: p.price,
        costPrice: Value(p.costPrice),
        stock: p.stock,
        reorderPoint: Value(p.reorderPoint),
        trackStock: Value(p.trackStock),
      ),
  ]);
  await db.upsertCategories([
    CategoriesCompanion.insert(id: 'g1', name: 'Groceries'),
    CategoriesCompanion.insert(id: 'g2', name: 'Drinks'),
  ]);
  await db.addHeldSale(jsonEncode([for (final i in _sales.first.cart) i.toJson()]), note: 'Blue shirt');
  for (final s in _sales) {
    await db.insertSale(SalesCompanion.insert(
      transactionId: s.transactionId,
      timestamp: s.timestamp,
      payloadJson: jsonEncode(s.toJson()),
      total: s.total,
      customerName: Value(s.customerName),
    ));
  }
  for (final (i, delta) in const [12.0, -2.0].indexed) {
    await db.insertStockMovement(StockMovementsCompanion.insert(
      productId: _products[i].id,
      productName: _products[i].name,
      delta: delta,
      previousStock: 30,
      newStock: 30 + delta,
      reason: delta > 0 ? 'Shipment received' : 'Damaged',
      createdAt: now,
    ));
  }
  await db.insertExpense(ExpensesCompanion.insert(
    id: 'x1',
    date: '2026-12-26',
    description: 'Taxi to the supplier',
    amount: 60,
    expenseAccountId: 'e1',
    expenseAccountName: 'Transport',
    paymentAccountId: 'a1',
    paymentAccountName: 'Cash',
    createdAt: now,
  ));
  await db.into(db.syncQueue).insert(SyncQueueCompanion.insert(
        endpoint: '/sales',
        bodyJson: '{}',
        refKey: Value(_sales.first.transactionId),
        createdAt: now,
        retries: const Value(3),
        lastError: const Value('Product no longer exists'),
        deadLetter: const Value(1),
      ));
  if (!counting) return;
  await db.seedStockTakeItems([
    for (final p in _products.where((p) => p.trackStock))
      StockTakeItemsCompanion.insert(
        productId: p.id,
        productName: p.name,
        productSku: p.sku,
        expectedQty: p.stock,
        sessionStartedAt: now,
      ),
  ]);
  await db.recordStockTakeCount('p1', 42);
  await db.recordStockTakeCount('p2', 1);
}

/// A sheet that opens itself, as a button on a screen would open it.
Widget _sheet(Future<void> Function(BuildContext, TillStockDesk) open) => Consumer(
      builder: (context, ref, _) {
        ref.watch(checkItemsProvider);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted && ModalRoute.of(context)!.isCurrent) open(context, ref.read(stockDeskProvider));
        });
        return const SizedBox();
      },
    );

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUpAll(() async {
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    for (final plugin in const [
      'dev.fluttercommunity.plus/connectivity',
      'dev.fluttercommunity.plus/connectivity_status',
      'dev.fluttercommunity.plus/package_info',
      'plugins.it_nomads.com/flutter_secure_storage',
      'plugins.flutter.io/path_provider',
      'window_manager',
      'net.nfet.printing',
    ]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(plugin),
        (call) async => switch (call.method) {
          'check' => <String>['wifi'],
          'listPrinters' => [
              {'url': 'p1', 'name': 'XP-58 Receipt', 'model': '', 'location': '', 'comment': '', 'default': true, 'available': true},
            ],
          _ => null,
        },
      );
    }
    final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final f in manifest.cast<Map<String, dynamic>>()) {
      final family = f['family'] as String;
      if (family != AppTokens.fontFamily && family != 'MaterialIcons' && !family.contains('MaterialSymbolsRounded')) continue;
      final loader = FontLoader(family);
      for (final a in f['fonts'] as List) {
        loader.addFont(rootBundle.load((a as Map)['asset'] as String));
      }
      await loader.load();
    }
  });

  Future<void> draw(
    WidgetTester tester,
    String name,
    Size size,
    Widget child, {
    String? role = 'admin',
    bool dialog = false,
    bool cart = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = AppPrefs(await SharedPreferences.getInstance());
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(() async {
      await _seed(db, counting: name == 'stock-take-counting');
      // A crate's price typed as the cost of one.
      if (name == 'stock' || name == 'd-fix-run') {
        await db.updateProductRow('p2', const ProductsCompanion(costPrice: Value(755)));
      }
    });
    final boundary = GlobalKey();

    final container = ProviderContainer(overrides: [
      appPrefsProvider.overrideWithValue(prefs),
      apiClientProvider.overrideWithValue(_FakeApi()),
      appDatabaseProvider.overrideWithValue(db),
      authStateProvider.overrideWith((ref) => _Auth(ref.watch(authRepositoryProvider), role)),
      posDataProvider.overrideWith(_Pos.new),
      filteredInventoryProvider.overrideWith((ref) => Stream.value(_products)),
      inventoryStatsProvider.overrideWith((ref) => Stream.value(const InventoryStats(
            total: 10, lowStock: 2, outOfStock: 1, totalStockValue: 1, totalRetailValue: 2))),
      pendingStockAdjustmentsProvider.overrideWith((ref) => Stream.value(2)),
      failedStockAdjustmentsProvider.overrideWith((ref) => Stream.value(1)),
      dashboardStatsProvider.overrideWith((ref) => AsyncValue.data(_stats())),
      syncStatusProvider.overrideWith((ref) => const Stream.empty()),
      zraStatusProvider.overrideWith((ref) => const Stream.empty()),
      salesHistoryProvider.overrideWith((ref) async => SalesHistoryResult(sales: _sales, fromServer: true)),
    ]);
    if (cart) {
      container.read(cartProvider.notifier)
        ..setPaymentMethod('Cash')
        ..addProduct(_products[1])
        ..addProduct(_products[2])
        ..addProduct(_products[2])
        ..addProduct(_products[7])
        ..setCashReceived(1000);
    }

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _dark ? AppTheme.dark() : AppTheme.light(),
          home: dialog
              ? Builder(
                  builder: (context) => Scaffold(
                    body: Center(
                      child: TextButton(
                        onPressed: () => showDialog<void>(context: context, builder: (_) => child),
                        child: const Text('open'),
                      ),
                    ),
                  ),
                )
              : child,
        ),
      ),
    ));
    if (dialog) await tester.tap(find.text('open'));
    // Not pumpAndSettle: a spinner on one screen would never settle.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    if (_shots != null) {
      await tester.runAsync(() async {
        for (final e in find.byType(Image).evaluate()) {
          await precacheImage((e.widget as Image).image, e, onError: (_, _) {});
        }
      });
      await tester.pump();
      await tester.runAsync(() async {
        final image = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$_shots/$name-${size.width.toInt()}.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    final error = tester.takeException();
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(minutes: 1));
    // Not awaited: closing waits on streams that the test's clock has stopped.
    unawaited(db.close());
    await tester.pump(const Duration(seconds: 1));
    expect(error, isNull, reason: '$name at ${size.width.toInt()}x${size.height.toInt()}');
  }

  const sizes = [Size(1366, 768), Size(1024, 700), Size(820, 600)];
  final owing = Owing.fromJson(_owing);

  final screens = <String, (Widget, String?, bool)>{
    'till': (const AppShell(), 'admin', true),
    'till-empty': (const AppShell(), 'staff', false),
    'stock': (const InventoryScreen(), 'admin', false),
    'stock-staff': (const InventoryScreen(), 'staff', false),
    'stock-take': (const StockTakeScreen(), 'admin', false),
    'stock-take-counting': (const StockTakeScreen(), 'admin', false),
    'reports': (const ReportsScreen(), 'admin', false),
    'today': (const DashboardScreen(), 'admin', false),
    'my-figures': (const ScorecardScreen(), 'staff', false),
    'customers': (const CustomersScreen(), 'admin', false),
    'collect': (CollectScreen(settings: _settings), 'admin', false),
    'history': (const SalesHistoryScreen(), 'admin', false),
    'settings': (const TillSettingsScreen(), 'admin', false),
    'guide': (const UserGuideScreen(), 'admin', false),
    'locked': (const SubscriptionGate(), 'admin', false),
    'login': (const LoginScreen(), null, false),
    'register': (const RegisterScreen(), null, false),
    'store-setup': (const StoreSetupScreen(), 'admin', false),
  };
  for (final s in screens.entries) {
    testWidgets('${s.key} fits', (tester) async {
      for (final size in sizes) {
        await draw(tester, s.key, size, s.value.$1, role: s.value.$2, cart: s.value.$3);
      }
    });
  }

  final dialogs = <String, Widget>{
    'd-new-product': const ProductCreateDialog(),
    'd-edit-product': ProductEditDialog(product: _products[1]),
    'd-pick-product': ProductPickerDialog(settings: _settings, title: 'Receive stock', subtitle: 'Pick the product'),
    'd-pick-category': const CategoryPickerDialog(),
    'd-receive-stock': _sheet((c, desk) => openStockSheet(c, desk, checkItemOf(_products[1]))),
    'd-count-stock': _sheet((c, desk) => openStockSheet(c, desk, checkItemOf(_products[1]), direction: StockDirection.count)),
    'd-change-cost': _sheet((c, desk) => openCostSheet(c, desk, checkItemOf(_products[1]))),
    'd-fix-run': _sheet((c, desk) => openFixRun(c, desk)),
    'd-stock-activity': const StockActivityDialog(),
    'd-cash-drawer': CashDrawerDialog(settings: _settings),
    'd-customer': CustomerCaptureDialog(customers: _customers),
    'd-diagnostics': const DiagnosticsDialog(),
    'd-due-date': const DueDateDialog(customerName: 'Mwansa Banda', amount: 'K158.90'),
    'd-exchange': ExchangeDialog(sale: _sales.first, settings: _settings),
    'd-held': const HeldSalesDialog(),
    'd-open-bills': OpenTabsDialog(settings: _settings),
    'd-printer': const PrinterSettingsDialog(),
    'd-receipt': ReceiptDialog(sale: _sales.first, settings: _settings, attendedBy: 'Mary Tembo'),
    'd-receipt-options': const ReceiptOptionsDialog(current: ReceiptMode.ask),
    'd-expense': RecordExpenseDialog(settings: _settings),
    'd-find-sale': FindSaleDialog(settings: _settings),
    'd-return': ReturnFormDialog(sale: _sales.first, settings: _settings),
    'd-out-of-stock': OutOfStockDialog(product: _products[3], settings: _settings),
    'd-low-stock': LowStockAlertDialog(product: _products[1], remaining: 3),
    'd-table-codes': TableCodesDialog(settings: _settings, canManage: true),
    'd-table-orders': TableOrdersDialog(settings: _settings, acceptLabel: 'Accept and ring up', onAccept: (_) async => true),
    'd-receive-payment': ReceivePaymentDialog(customer: owing.customers.first, settings: _settings),
  };
  for (final d in dialogs.entries) {
    testWidgets('${d.key} fits', (tester) async {
      for (final size in const [Size(1024, 700), Size(820, 600)]) {
        await draw(tester, d.key, size, d.value, dialog: true);
      }
    });
  }
}
