import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money.dart';
import '../../core/payment_methods.dart';
import '../../core/tax/tax_engine.dart';
import '../../data/models/customer.dart';
import '../../data/models/open_tab.dart';
import '../../data/models/product.dart';
import '../../data/models/sale.dart';
import 'price_cart.dart';

enum DiscountType { amount, percentage }

class CartTotals {
  const CartTotals({
    required this.subtotal,
    required this.discountAmount,
    required this.tax,
    required this.totalBeforeCredit,
    required this.appliedStoreCredit,
    required this.exchangeCredit,
    required this.refundDue,
    required this.total,
    required this.itemCount,
    this.byClass = const [],
  });

  final double subtotal;
  final double discountAmount;
  final double tax;
  final double totalBeforeCredit;
  final double appliedStoreCredit;

  /// Value of goods brought back in an exchange, already refunded by the
  /// return. It pays for the replacement items before any cash changes hands.
  final double exchangeCredit;

  /// When the goods brought back are worth MORE than the replacements, this is
  /// what the shop hands back in cash. [total] is then zero — there is nothing
  /// left to collect.
  final double refundDue;
  final double total;
  final int itemCount;

  /// Tax split by class, in the order a VAT return reads it. Empty for an
  /// empty basket. Kept on the totals so a receipt can print the split that
  /// adds up to the tax above it rather than re-deriving it from a rate.
  final List<TaxClassTotal> byClass;
}

class CartState {
  CartState({
    this.items = const [],
    this.discount = 0,
    this.discountType = DiscountType.amount,
    this.customer,
    this.customerPhone,
    this.appliedStoreCredit = 0,
    this.paymentMethod,
    this.cashReceived = 0,
    this.mobileMoneyId = '',
    this.taxRate = 0,
    this.pricesIncludeTax = false,
    this.exchangeCredit = 0,
    this.exchangeSaleId,
    this.exchangeReturnId,
  });

  final List<CartItem> items;
  final double discount;
  final DiscountType discountType;
  final Customer? customer;

  /// The number collected at the till for this sale. It goes on the sale as
  /// well as on the customer, because a customer saved with no connection
  /// holds a local id the server has never seen — the number is what lets the
  /// server match or create the right record when the sale lands.
  final String? customerPhone;
  final double appliedStoreCredit;
  final String? paymentMethod;
  final double cashReceived;

  /// The operator's transaction ID, when the cashier typed one.
  final String mobileMoneyId;
  final double taxRate; // percent, e.g. 7.5

  /// Shelf prices already contain the tax, so it is extracted from the price
  /// rather than added on top. Most retail here quotes prices this way, and
  /// adding tax to an inclusive price charges it twice.
  final bool pricesIncludeTax;

  /// Credit from goods a customer brought back, to be spent on this sale.
  final double exchangeCredit;

  /// The sale those goods came from — shown at the till so the cashier can see
  /// which receipt is being exchanged against.
  final String? exchangeSaleId;

  /// The return that produced the credit. Once the sale is charged the till
  /// reports back how much of that refund the replacements covered.
  final String? exchangeReturnId;

  CartState copyWith({
    List<CartItem>? items,
    double? discount,
    DiscountType? discountType,
    Customer? customer,
    bool clearCustomer = false,
    String? customerPhone,
    bool clearCustomerPhone = false,
    double? appliedStoreCredit,
    String? paymentMethod,
    double? cashReceived,
    String? mobileMoneyId,
    double? taxRate,
    bool? pricesIncludeTax,
    double? exchangeCredit,
    String? exchangeSaleId,
    String? exchangeReturnId,
    bool clearExchange = false,
  }) {
    return CartState(
      items: items ?? this.items,
      discount: discount ?? this.discount,
      discountType: discountType ?? this.discountType,
      customer: clearCustomer ? null : (customer ?? this.customer),
      customerPhone: clearCustomerPhone ? null : (customerPhone ?? this.customerPhone),
      appliedStoreCredit: appliedStoreCredit ?? this.appliedStoreCredit,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      cashReceived: cashReceived ?? this.cashReceived,
      mobileMoneyId: mobileMoneyId ?? this.mobileMoneyId,
      taxRate: taxRate ?? this.taxRate,
      pricesIncludeTax: pricesIncludeTax ?? this.pricesIncludeTax,
      exchangeCredit: clearExchange ? 0 : (exchangeCredit ?? this.exchangeCredit),
      exchangeSaleId: clearExchange ? null : (exchangeSaleId ?? this.exchangeSaleId),
      exchangeReturnId: clearExchange ? null : (exchangeReturnId ?? this.exchangeReturnId),
    );
  }

  /// What the customer sees: the basket at shelf prices.
  double get grossSubtotal => items.fold<double>(0, (sum, it) => sum + it.lineTotal);

  /// The discount in the terms prices are quoted in — what "K20 off" means to
  /// the person being given it. The engine spreads it across the lines from
  /// here.
  double get discountAsEntered {
    if (discountType == DiscountType.percentage) {
      return grossSubtotal * (discount / 100);
    }
    return discount.clamp(0, grossSubtotal).toDouble();
  }

  /// Tax, line by line, through the engine the server and the other two
  /// clients all run. A basket mixing zero-rated staples with standard-rated
  /// goods is taxed per line; one rate on the subtotal charges the wrong
  /// amount on every mixed basket, and the server would then correct the total
  /// after the customer had already been quoted it.
  TaxResult get taxResult => computeTax(
        [
          for (final item in items)
            TaxLine(
              price: item.price,
              quantity: item.quantity,
              taxClass: toTaxClass(item.taxClass),
            ),
        ],
        discountAsEntered,
        TaxConfig(
          standardRatePct: taxRate,
          pricesIncludeTax: pricesIncludeTax,
        ),
      );

  CartTotals totals() {
    final taxes = taxResult;
    // Ex-tax, so the figure shown at the till, the figure printed and the
    // figure stored on the sale are all the same one.
    final subtotal = taxes.subtotal;
    final discountAmount = taxes.discount;
    final tax = taxes.tax;
    final totalBeforeCredit = taxes.total;
    final credit = appliedStoreCredit.clamp(0, totalBeforeCredit).toDouble();
    final afterStoreCredit = totalBeforeCredit - credit;
    // The exchange credit is money the customer has ALREADY paid, so it settles
    // the replacement goods before any cash is asked for. Anything left over is
    // handed back rather than kept.
    final exchange = exchangeCredit.clamp(0, afterStoreCredit).toDouble();
    final refundDue = (exchangeCredit - exchange).clamp(0, double.infinity).toDouble();
    // To the ngwee: K100.10 less K30.05 came out a hair over K70.05, and the
    // exact cash was refused as not enough.
    final total = round2(afterStoreCredit - exchange);
    final itemCount = items.length;
    return CartTotals(
      subtotal: subtotal,
      discountAmount: discountAmount,
      tax: tax,
      totalBeforeCredit: totalBeforeCredit,
      appliedStoreCredit: credit,
      exchangeCredit: exchange,
      refundDue: refundDue,
      total: total,
      itemCount: itemCount,
      byClass: taxes.byClass,
    );
  }
}

/// A sale put aside, with everything it needs to be picked up as it was: who
/// it is for, their discount, and any credit from goods they brought back.
class HeldCart {
  const HeldCart._(this.cart, this.bill);
  final CartState cart;

  /// The open bill this sale pays, so that recalling it still closes the bill.
  final OpenTab? bill;

  static String encode(CartState cart, {OpenTab? bill}) => jsonEncode({
        'bill': ?bill?.toJson(),
        'items': cart.items.map((e) => e.toJson()).toList(),
        'discount': cart.discount,
        'discountType': cart.discountType.name,
        if (cart.customer != null) 'customer': cart.customer!.toJson(),
        if (cart.customerPhone != null) 'customerPhone': cart.customerPhone,
        if (cart.exchangeCredit > 0) ...{
          'exchangeCredit': cart.exchangeCredit,
          'exchangeSaleId': cart.exchangeSaleId,
          'exchangeReturnId': cart.exchangeReturnId,
        },
      });

  /// Sales held before this carried a bare list of lines; they still open.
  factory HeldCart.decode(String json) {
    final raw = jsonDecode(json);
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{'items': raw};
    final customer = map['customer'];
    return HeldCart._(CartState(
      items: [
        for (final e in (map['items'] as List? ?? const []))
          CartItem.fromJson(Map<String, dynamic>.from(e as Map)),
      ],
      discount: (map['discount'] as num?)?.toDouble() ?? 0,
      discountType: map['discountType'] == DiscountType.percentage.name
          ? DiscountType.percentage
          : DiscountType.amount,
      customer: customer is Map ? Customer.fromJson(Map<String, dynamic>.from(customer)) : null,
      customerPhone: map['customerPhone']?.toString(),
      exchangeCredit: (map['exchangeCredit'] as num?)?.toDouble() ?? 0,
      exchangeSaleId: map['exchangeSaleId']?.toString(),
      exchangeReturnId: map['exchangeReturnId']?.toString(),
    ), map['bill'] is Map ? OpenTab.fromJson(Map<String, dynamic>.from(map['bill'] as Map)) : null);
  }
}

/// The day sales are being recorded for: null is today. It outlives the sale,
/// so a day of paper books can be typed up without choosing the date each time;
/// the till shows a standing reminder while it is set.
final saleDateProvider = StateProvider<DateTime?>((ref) => null);

class CartController extends StateNotifier<CartState> {
  CartController() : super(CartState());

  static const _epsilon = 1e-9;

  bool _wholesale = false;
  Map<String, Product> _catalog = const {};

  /// Every change to the cart goes through here, and comes out at the prices
  /// this customer gets for these quantities — the web till re-prices on every
  /// render, so the total, the receipt and the sale cannot disagree.
  @override
  set state(CartState value) {
    final priced = priceCart(
      value.items,
      _catalog,
      enabled: _wholesale,
      buyer: value.customer?.isWholesale == true,
    );
    super.state = identical(priced, value.items) ? value : value.copyWith(items: priced);
  }

  /// The shop's wholesale switch and the catalogue the prices come from. Set
  /// from the till whenever either changes.
  void setWholesale({required bool enabled, required Iterable<Product> products}) {
    _wholesale = enabled;
    _catalog = {for (final p in products) p.id: p};
    state = state;
  }

  double _round(double q) => (q * 1000).round() / 1000;

  /// Returns null on success, or a reason string on failure (e.g. out of stock).
  /// [units] adds that many at once — a scanned carton.
  String? addProduct(Product product, {double? units}) {
    if (!product.isActive) return 'Product is archived';
    if (!product.sellsAtTill) {
      return 'An ingredient is cooked, not sold. Sell the dish it goes into.';
    }
    final step = units ?? product.step;
    final existing = state.items.where((i) => i.productId == product.id).toList();
    final inCart = existing.isEmpty ? 0.0 : existing.first.quantity;
    final next = _round(inCart + step);
    // A made-to-order item (a restaurant's food) has no stock to run out of,
    // so the ceiling does not apply to it. Refusing the sale because a figure
    // nobody maintains reads zero would stop the kitchen selling what it is
    // plainly cooking.
    if (product.trackStock && next > product.stock + _epsilon) {
      return 'Out of stock';
    }
    if (existing.isEmpty) {
      state = state.copyWith(items: [
        CartItem(
          productId: product.id,
          name: product.name,
          sku: product.sku,
          price: product.price,
          // The shelf price, kept so a wholesale shop can re-price the line
          // as the quantity or the customer changes.
          listPrice: product.price,
          quantity: step,
          stock: product.stock,
          unitOfMeasure: product.unitOfMeasure,
          costPrice: product.costPrice,
          trackStock: product.trackStock,
          taxClass: product.taxClass,
        ),
        ...state.items,
      ]);
    } else {
      _updateQty(product.id, next);
    }
    return null;
  }

  void setQuantity(String productId, double quantity) {
    final item = state.items.firstWhere((i) => i.productId == productId, orElse: () => _missing());
    if (item.productId.isEmpty) return;
    final clamped = _round(quantity.clamp(0, item.maxQuantity).toDouble());
    if (clamped <= 0) {
      remove(productId);
      return;
    }
    _updateQty(productId, clamped);
  }

  /// Which line is meant. A bill can hold one product at two prices, so the row
  /// that was pressed says so; anything else means the first of that product.
  int _at(String productId, CartItem? line) {
    final exact = line == null ? -1 : state.items.indexWhere((i) => identical(i, line));
    return exact >= 0 ? exact : state.items.indexWhere((i) => i.productId == productId);
  }

  void increment(String productId, {CartItem? line}) {
    final at = _at(productId, line);
    if (at < 0) return;
    final item = state.items[at];
    final next = _round(item.quantity + item.step);
    if (next > item.maxQuantity + _epsilon) return;
    _updateQty(productId, next, line: item);
  }

  /// Put a basket back exactly as it was, for the Undo after clearing it.
  void restore(CartState previous) => state = previous;

  void decrement(String productId, {CartItem? line}) {
    final at = _at(productId, line);
    if (at < 0) return;
    final item = state.items[at];
    final next = _round(item.quantity - item.step);
    if (next <= 0) {
      remove(productId, line: item);
    } else {
      _updateQty(productId, next, line: item);
    }
  }

  void _updateQty(String productId, double q, {CartItem? line}) {
    final at = _at(productId, line);
    state = state.copyWith(
      items: [
        for (final (n, i) in state.items.indexed) n == at ? i.copyWith(quantity: q) : i,
      ],
    );
  }

  void remove(String productId, {CartItem? line}) {
    final at = _at(productId, line);
    if (at < 0) return;
    state = state.copyWith(items: [...state.items]..removeAt(at));
  }

  /// Put an already-built line on the cart, as it stands.
  ///
  /// Used when a bill is brought back to the till: the line's price was frozen
  /// when the table ordered it, so re-deriving it from the catalog through
  /// [addProduct] would silently reprice a bill at today's menu. Appended, not
  /// prepended, so a recalled bill reads in the order it was ordered.
  void addLine(CartItem item) {
    final at = state.items.indexWhere(
      (i) => i.productId == item.productId && i.price == item.price && i.listPrice == item.listPrice,
    );
    state = state.copyWith(
      items: at < 0
          ? [...state.items, item]
          : [
              for (final (n, i) in state.items.indexed)
                n == at ? i.copyWith(quantity: _round(i.quantity + item.quantity)) : i,
            ],
    );
  }

  void clear() {
    // The exchange credit belongs to the sale being rung, so it goes with it —
    // carrying it into the next customer's sale would give their goods away.
    state = CartState(
      taxRate: state.taxRate,
      pricesIncludeTax: state.pricesIncludeTax,
      paymentMethod: state.paymentMethod,
    );
  }

  /// Money from goods a customer brought back, to spend on the replacements.
  /// Set once the return has been recorded, so the credit always corresponds to
  /// a refund that actually happened.
  void applyExchangeCredit(double amount, {String? fromSaleId, String? returnId}) {
    state = state.copyWith(
      exchangeCredit: (state.exchangeCredit + amount).clamp(0, double.infinity).toDouble(),
      exchangeSaleId: fromSaleId,
      exchangeReturnId: returnId,
    );
  }

  void clearExchange() {
    state = state.copyWith(clearExchange: true);
  }

  /// Bring a held sale back onto an empty till, keeping the till's own tax
  /// settings and payment method.
  void resumeHeld(HeldCart held) {
    final c = held.cart;
    state = CartState(
      items: c.items,
      discount: c.discount,
      discountType: c.discountType,
      customer: c.customer,
      customerPhone: c.customerPhone,
      paymentMethod: state.paymentMethod,
      taxRate: state.taxRate,
      pricesIncludeTax: state.pricesIncludeTax,
      exchangeCredit: c.exchangeCredit,
      exchangeSaleId: c.exchangeSaleId,
      exchangeReturnId: c.exchangeReturnId,
    );
  }

  void setDiscount(double value, DiscountType type) {
    state = state.copyWith(discount: value, discountType: type);
  }

  void setCustomer(Customer? customer) {
    if (customer == null) {
      // Taking the customer off the sale takes their number with them.
      state = state.copyWith(
        clearCustomer: true,
        clearCustomerPhone: true,
        appliedStoreCredit: 0,
      );
    } else {
      // Somebody else: the last customer's credit is not theirs to spend, and
      // the last customer's number would be saved as theirs.
      final before = state.customer;
      final swapped = before != null && before.id != customer.id;
      final phone = customer.phone ?? (swapped ? null : state.customerPhone);
      state = state.copyWith(
        customer: customer,
        customerPhone: phone,
        clearCustomerPhone: phone == null,
        appliedStoreCredit: swapped ? 0 : null,
      );
    }
  }

  /// The number collected at the till, which travels on the sale — see
  /// [CartState.customerPhone].
  void setCustomerPhone(String? phone) {
    final trimmed = phone?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      state = state.copyWith(clearCustomerPhone: true);
    } else {
      state = state.copyWith(customerPhone: trimmed);
    }
  }

  void applyStoreCredit() {
    final t = state.totals();
    if (t.appliedStoreCredit > 0) {
      state = state.copyWith(appliedStoreCredit: 0);
    } else {
      final credit = state.customer?.storeCredit ?? 0;
      final toApply = credit.clamp(0, t.totalBeforeCredit).toDouble();
      state = state.copyWith(appliedStoreCredit: toApply);
    }
  }

  void setPaymentMethod(String? method) {
    state = state.copyWith(paymentMethod: method, cashReceived: 0, mobileMoneyId: '');
  }

  void setMobileMoneyId(String id) {
    state = state.copyWith(mobileMoneyId: id.trim());
  }

  void setCashReceived(double value) {
    state = state.copyWith(cashReceived: value);
  }

  /// The store's tax configuration, set from Settings whenever it changes.
  /// Rate and inclusive-pricing travel together because the engine needs both
  /// to be right about a single line — an inclusive price taxed as exclusive
  /// is charged twice.
  void setTaxConfig({required double ratePct, required bool pricesIncludeTax}) {
    state = state.copyWith(
      taxRate: ratePct,
      pricesIncludeTax: pricesIncludeTax,
    );
  }

  CartItem _missing() => CartItem(
        productId: '',
        name: '',
        sku: '',
        price: 0,
        quantity: 0,
        stock: 0,
      );
}

final StateNotifierProvider<CartController, CartState> cartProvider =
    StateNotifierProvider<CartController, CartState>((ref) {
  return CartController();
});

/// Human-readable reason the cart can't be charged yet, or null when it can.
final Provider<String?> chargeBlockerProvider = Provider<String?>((ref) {
  final cart = ref.watch(cartProvider);
  if (cart.items.isEmpty) return 'Add items to the cart';
  if (cart.paymentMethod == null) return 'Choose a payment method';
  // Name-based, unlike the rest of the till: this provider has no settings to
  // consult. It only decides the wording of a hint, never whether the sale is
  // allowed — the checkout panel makes that call with the store's own method
  // list via StoreSettings.isCashMethod.
  final isCash = moneyKindFor(cart.paymentMethod) == MoneyKind.cash;
  if (isCash && cart.cashReceived < cart.totals().total) {
    return 'Enter enough cash';
  }
  return null;
});
