import '../../core/payment_methods.dart';
import '../../core/trading_day.dart';

class PaymentMethod {
  const PaymentMethod({required this.id, required this.name});
  final String id;
  final String name;

  factory PaymentMethod.fromJson(Map<String, dynamic> json) => PaymentMethod(
        id: (json['id'] ?? json['name'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

class StoreSettings {
  StoreSettings({
    this.storeName = 'SalePilot Store',
    this.currencyCode = 'ZMW',
    this.currencySymbol = 'K',
    this.currencyPosition = 'before',
    this.taxRate = 0,
    this.taxName = 'Tax',
    this.paymentMethods = const [],
    this.address,
    this.phone,
    this.email,
    this.tpin,
    this.receiptFooter,
    this.storedDayStartHour,
    this.businessMode = 'retail',
    this.businessTypes = const [],
    this.pricesIncludeTax = false,
    this.wholesaleEnabled = false,
    this.enableStoreCredit = false,
    this.lowStockThreshold = 0,
  });

  final String storeName;
  final String currencyCode;
  final String currencySymbol;

  /// 'before' or 'after' the amount.
  final String currencyPosition;
  final double taxRate; // percent, e.g. 7.5
  final String taxName;
  final List<PaymentMethod> paymentMethods;
  final String? address;
  final String? phone;
  final String? email;

  /// Tax number, printed on receipts.
  final String? tpin;
  final String? receiptFooter;

  /// 'retail' or 'hospitality'. A hospitality till sells from menu sections
  /// onto open bills and prints a bill before the receipt. Defaults to retail,
  /// so a till whose settings have not loaded shows the register it always had
  /// rather than flickering into a menu the shop never asked for.
  final String businessMode;

  /// The business types picked at registration, used only for the venue's own
  /// wording: a bar's bills are tabs, a restaurant's are tables.
  final List<String> businessTypes;

  /// Shelf prices already contain tax, so a bill extracts it rather than
  /// adding it on top.
  final bool pricesIncludeTax;

  /// The shop sells wholesale: wholesale buyers, quantity breaks, packs.
  final bool wholesaleEnabled;

  /// The shop gives store credit. Off means a balance is neither spent at the
  /// till nor added to by a refund, as on the web and the phone.
  final bool enableStoreCredit;

  /// The shop's own low-stock default, for products with no reorder point of
  /// their own. `store_settings.low_stock_threshold` on the server.
  ///
  /// Absent from this model until now, which is why the till's six low-stock
  /// checks compared against the product's reorder point alone: there was
  /// nothing to fall back TO, so a product without one was never low. 0 means
  /// unset, and `core/reorder.dart` then uses its own fallback of 5.
  final double lowStockThreshold;

  /// The hour this shop's day starts, as stored; null when it never chose.
  final int? storedDayStartHour;

  /// The hour in force — see `core/trading_day.dart`.
  int get dayStartHour =>
      dayStartHourFrom(storedDayStartHour, hospitality: isHospitality);

  bool get isHospitality => businessMode == 'hospitality';

  /// What this venue calls the thing a bill is opened against. One word, and
  /// it is the difference between software that fits the room and software the
  /// staff translate in their heads.
  String get billNoun {
    if (businessTypes.contains('bar_pub')) return 'Tab';
    if (businessTypes.contains('cafe') && !businessTypes.contains('food_beverage')) return 'Order';
    return 'Table';
  }

  /// Last-resort list, used only before settings have loaded or for a store
  /// with none configured. Deliberately identical to what the server seeds a
  /// new store with (settings.controller defaults) — when the two lists
  /// disagreed, a till showed "Card" while the store's own settings offered
  /// "AIRTEL", and the method recorded on the sale matched nothing in Settings.
  static const _defaultMethods = <PaymentMethod>[
    PaymentMethod(id: 'cash', name: 'CASH'),
    PaymentMethod(id: 'airtel', name: 'AIRTEL'),
    PaymentMethod(id: 'mtn', name: 'MTN'),
  ];

  List<PaymentMethod> get effectiveMethods =>
      paymentMethods.isNotEmpty ? paymentMethods : _defaultMethods;

  /// The configured method with this name, or null if it isn't one of the
  /// store's. Used to keep what a sale records tied to Settings rather than to
  /// whatever string happened to be on the button.
  PaymentMethod? methodByName(String? name) {
    if (name == null || name.isEmpty) return null;
    for (final m in effectiveMethods) {
      if (m.name.toLowerCase() == name.toLowerCase()) return m;
    }
    return null;
  }

  /// Does this method take physical cash (and therefore need an amount
  /// tendered and change worked out)?
  ///
  /// Decided by the configured method's ID first, so a store that renames its
  /// cash method — "Ndalama", "Till" — still gets the cash box. The name is
  /// only a fallback for older settings rows that carry no meaningful id.
  bool isCashMethod(String? name) {
    final method = methodByName(name);
    final id = method?.id.toLowerCase() ?? '';
    if (id == 'cash' || id == 'pm_cash') return true;
    final known = method?.name ?? name ?? '';
    return known.isNotEmpty && moneyKindFor(known) == MoneyKind.cash;
  }

  /// Mobile money carries an operator's transaction ID rather than cash given.
  bool isMobileMoneyMethod(String? name) =>
      (name ?? '').isNotEmpty && !isCashMethod(name) && moneyKindFor(name) == MoneyKind.mobileMoney;

  static double _toDouble(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  factory StoreSettings.fromJson(Map<String, dynamic> json) {
    final pm = json['paymentMethods'];
    // GET /settings nests currency as { symbol, code, position } and calls the
    // receipt text "receiptMessage"; flat keys are kept as fallbacks.
    final currency = json['currency'] is Map ? json['currency'] as Map : const {};
    return StoreSettings(
      storeName: (json['storeName'] ?? json['name'] ?? 'SalePilot Store').toString(),
      currencyCode: (currency['code'] ?? json['currencyCode'] ?? 'ZMW').toString(),
      currencySymbol: (currency['symbol'] ?? json['currencySymbol'] ?? 'K').toString(),
      currencyPosition:
          (currency['position'] ?? json['currencyPosition']) == 'after' ? 'after' : 'before',
      taxRate: _toDouble(json['taxRate']),
      taxName: (json['taxName'] ?? 'Tax').toString(),
      paymentMethods: pm is List
          ? pm.map((e) => PaymentMethod.fromJson(Map<String, dynamic>.from(e as Map))).toList()
          : const [],
      address: json['address']?.toString(),
      phone: json['phone']?.toString(),
      email: json['email']?.toString(),
      tpin: json['tpin']?.toString(),
      storedDayStartHour: json['dayStartHour'] == null
          ? null
          : dayStartHourFrom(json['dayStartHour'], hospitality: false),
      receiptFooter: (json['receiptMessage'] ?? json['receiptFooter'])?.toString(),
      // Anything but the known hospitality value is retail: an unexpected
      // string must not put a shop's till into a mode it cannot use.
      businessMode: json['businessMode']?.toString() == 'hospitality' ? 'hospitality' : 'retail',
      businessTypes: json['businessTypes'] is List
          ? (json['businessTypes'] as List).map((e) => e.toString()).toList()
          : const [],
      pricesIncludeTax: json['pricesIncludeTax'] == true,
      wholesaleEnabled: (json['wholesaleEnabled'] ?? json['wholesale_enabled']) == true,
      enableStoreCredit: (json['enableStoreCredit'] ?? json['enable_store_credit']) == true,
      lowStockThreshold:
          double.tryParse(
            '${json['lowStockThreshold'] ?? json['low_stock_threshold'] ?? ''}',
          ) ??
          0,
    );
  }

  Map<String, dynamic> toJson() => {
        'storeName': storeName,
        'currencyCode': currencyCode,
        'currencySymbol': currencySymbol,
        'currencyPosition': currencyPosition,
        'taxRate': taxRate,
        'taxName': taxName,
        'paymentMethods': paymentMethods.map((e) => e.toJson()).toList(),
        if (address != null) 'address': address,
        if (phone != null) 'phone': phone,
        if (email != null) 'email': email,
        if (tpin != null) 'tpin': tpin,
        if (storedDayStartHour != null) 'dayStartHour': storedDayStartHour,
        if (receiptFooter != null) 'receiptFooter': receiptFooter,
        'businessMode': businessMode,
        'businessTypes': businessTypes,
        'pricesIncludeTax': pricesIncludeTax,
        'wholesaleEnabled': wholesaleEnabled,
        'enableStoreCredit': enableStoreCredit,
        'lowStockThreshold': lowStockThreshold,
      };
}
