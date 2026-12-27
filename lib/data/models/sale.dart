import '../../core/money.dart';
import '../../core/tax/refund.dart';
import '../../core/tax/tax_engine.dart';

class CartItem {
  CartItem({
    required this.productId,
    required this.name,
    required this.sku,
    required this.price,
    required this.quantity,
    required this.stock,
    this.unitOfMeasure = 'unit',
    this.costPrice,
    this.trackStock = true,
    this.returnedQuantity = 0,
    String taxClass = 'standard',
    this.listPrice,
    this.soldAs,
    this.priceReason,
  }) : taxClass = normalizeTaxClass(taxClass);

  final String productId;
  final String name;
  final String sku;
  final double price;
  final double quantity;
  final double stock; // available stock when item was added
  final String unitOfMeasure;
  final double? costPrice;

  /// False for a made-to-order item: no stock ceiling on this line, and the
  /// server decrements nothing when the sale lands. Carried on the LINE, not
  /// looked up from the product, because a held sale is restored from JSON
  /// with no catalog beside it — and a restored line that lost the flag would
  /// be clamped against a stock figure of zero and silently vanish.
  final bool trackStock;

  /// How this line is taxed: 'standard', 'zero' or 'exempt'. Carried on the
  /// LINE for the same reason as [trackStock] — a held sale is restored from
  /// JSON with no catalog beside it, and a restored line that lost its class
  /// would be re-taxed as standard, quietly changing the total a customer was
  /// already quoted.
  final String taxClass;

  /// How many of this line have already been given back, as the server
  /// reports it. Needed to work out what a refund is worth — and so a cashier
  /// cannot select for return more than is still on the sale.
  final double returnedQuantity;

  /// The shelf price the line was rung up at. Present only on lines rung up
  /// at this till: a line off an open bill has none, because its price was
  /// agreed when it was ordered, so it is never re-priced.
  final double? listPrice;

  /// "3 × Carton (24) + 5", when packs made up the line (wholesale shops).
  final String? soldAs;

  /// Why the price is not the shelf price: wholesale, break or pack.
  final String? priceReason;

  /// Still on the sale and returnable.
  double get returnableQuantity {
    final left = quantity - returnedQuantity;
    return left < 0 ? 0 : left;
  }

  double get lineTotal => price * quantity;
  bool get isWeighed => unitOfMeasure == 'kg';
  double get step => isWeighed ? 0.1 : 1.0;

  /// The quantity ceiling for this line. A made-to-order item has none worth
  /// the name; the figure is finite only so arithmetic and JSON stay sane.
  double get maxQuantity => trackStock ? stock : 9999;

  CartItem copyWith({
    double? quantity,
    double? stock,
    double? price,
    String? soldAs,
    String? priceReason,
    bool clearPricing = false,
  }) =>
      CartItem(
        productId: productId,
        name: name,
        sku: sku,
        price: price ?? this.price,
        quantity: quantity ?? this.quantity,
        stock: stock ?? this.stock,
        unitOfMeasure: unitOfMeasure,
        costPrice: costPrice,
        trackStock: trackStock,
        taxClass: taxClass,
        returnedQuantity: returnedQuantity,
        listPrice: listPrice,
        soldAs: clearPricing ? soldAs : (soldAs ?? this.soldAs),
        priceReason: clearPricing ? priceReason : (priceReason ?? this.priceReason),
      );

  Map<String, dynamic> toJson() => {
        'productId': productId,
        'name': name,
        'sku': sku,
        'price': price,
        'quantity': quantity,
        'stock': stock,
        'unitOfMeasure': unitOfMeasure,
        if (costPrice != null) 'costPrice': costPrice,
        'trackStock': trackStock,
        'taxClass': taxClass,
        'returnedQuantity': returnedQuantity,
        if (listPrice != null) 'listPrice': listPrice,
        if (soldAs != null) 'soldAs': soldAs,
        if (priceReason != null) 'priceReason': priceReason,
      };

  static CartItem fromJson(Map<String, dynamic> json) {
    double td(dynamic v) {
      if (v == null) return 0;
      if (v is num) return v.toDouble();
      return double.tryParse(v.toString()) ?? 0;
    }

    return CartItem(
      productId: (json['productId'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      sku: (json['sku'] ?? '').toString(),
      price: td(json['price']),
      quantity: td(json['quantity']),
      stock: td(json['stock']),
      unitOfMeasure: (json['unitOfMeasure'] ?? 'unit').toString(),
      costPrice: json['costPrice'] == null ? null : td(json['costPrice']),
      // Absent means tracked, as everywhere else.
      trackStock: json['trackStock'] == null
          ? true
          : json['trackStock'] != false && json['trackStock'].toString() != 'false',
      taxClass: '${json['taxClass'] ?? json['tax_class'] ?? 'standard'}',
      returnedQuantity: td(json['returnedQuantity'] ?? json['returned_quantity']),
      listPrice: json['listPrice'] == null ? null : td(json['listPrice']),
      soldAs: json['soldAs']?.toString() ?? json['sold_as']?.toString(),
      priceReason: json['priceReason']?.toString(),
    );
  }
}

class Payment {
  Payment({
    required this.id,
    required this.date,
    required this.amount,
    required this.method,
    this.reference,
  });

  final String id;
  final String date;
  final double amount;
  final String method;
  final String? reference;

  factory Payment.fromJson(Map<String, dynamic> j) {
    final raw = j['amount'];
    return Payment(
      id: (j['id'] ?? '').toString(),
      date: (j['date'] ?? '').toString(),
      amount: raw is num ? raw.toDouble() : (double.tryParse('$raw') ?? 0),
      method: (j['method'] ?? '').toString(),
      reference: j['reference']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date,
        'amount': amount,
        'method': method,
        if (reference != null) 'reference': reference,
      };
}

class Sale {
  Sale({
    required this.transactionId,
    required this.timestamp,
    required this.cart,
    required this.subtotal,
    required this.tax,
    required this.discount,
    required this.total,
    required this.amountPaid,
    required this.paymentStatus,
    this.storeCreditUsed = 0,
    this.customerId,
    this.customerName,
    this.customerPhone,
    this.cashReceived,
    this.changeDue,
    this.dueDate,
    this.payments = const [],
    this.channel = 'pos',
    this.attendedBy,
    this.tabLabel,
    this.overrideId,
    this.soldBy,
    this.deliveryFee = 0,
    this.totalRefunded = 0,
    this.returnedOnAccount = 0,
    this.originalTotal,
    this.taxBreakdown,
  });

  final String transactionId;
  final String timestamp;
  final List<CartItem> cart;
  final double subtotal;
  final double tax;
  final double discount;
  final double total;
  final double amountPaid;
  final String paymentStatus; // 'paid' | 'unpaid' | 'partially_paid'
  final double storeCreditUsed;
  final String? customerId;
  final String? customerName;

  /// The number taken at the till. The server attaches it to the selected
  /// customer, or find-or-creates one by number when none was selected — which
  /// is how a customer taken down with no connection still reaches Customers.
  final String? customerPhone;
  final double? cashReceived;
  final double? changeDue;

  /// When an invoiced (unpaid) sale falls due. Null for a paid sale.
  final String? dueDate;
  final List<Payment> payments;
  final String channel;

  /// The cashier who rang the sale, as the server stamped it.
  ///
  /// Carried on the sale rather than taken from whoever is signed in, because
  /// a receipt reprinted next week must still name the person who served the
  /// customer — printing today's cashier onto last week's sale would be a
  /// quietly false record on a document a customer can keep.
  final String? attendedBy;

  /// The open bill this sale settled ("Table 4"), copied onto the sale so the
  /// receipt and the sales history still name it once the bill has been closed
  /// and put away. Descriptive only — it buys no trust and moves no money.
  final String? tabLabel;

  /// A manager's single-use approval for the discount on this sale, when the
  /// store's limits put it out of the cashier's hands. Spent by the server when
  /// the sale lands; absent on an ordinary sale.
  final String? overrideId;

  /// The cashier's note, from [AppUser.soldByToken] at the moment of sale.
  final String? soldBy;

  /// Part of [total] that is not goods, so a refund is not scaled against it.
  /// The desktop till never charges one; a sale raised elsewhere can.
  final double deliveryFee;

  /// Already given back on this sale. What is left is the ceiling on the next
  /// refund, and the server enforces it.
  final double totalRefunded;

  /// Of [totalRefunded], what came off what the customer owes instead of being
  /// paid back.
  final double returnedOnAccount;

  /// What the customer was CHARGED, before anything was given back.
  ///
  /// Not the same as [total], and the difference is a real trap. The sales
  /// endpoint sends `total` already net of refunds —
  /// `(s.total - COALESCE(ret.total_refunded, 0))` — while the return rule
  /// needs the charged figure, which is what the server itself reads straight
  /// off `sales.total` when it prices a return. Reading [total] as the charged
  /// total means a sale that has already had goods back is priced against a
  /// total that has had those refunds taken off once, and then has them taken
  /// off AGAIN as `alreadyRefunded` — so the second return on a sale is
  /// quoted too low, and quoted differently from what the server will pay.
  ///
  /// Null on a sale that has never been returned against, where [total] is
  /// the charged total. Use [chargedTotal], not either field directly.
  final double? originalTotal;

  /// The tax split as it was CHARGED, when the sale carries one. Its standard
  /// row holds the rate the customer actually paid, which a later rate change
  /// must not disturb when the goods come back.
  final List<SaleTaxRow>? taxBreakdown;

  /// What the customer paid for this sale, whichever field carries it.
  ///
  /// The one figure a refund must be worked out from. See [originalTotal].
  double get chargedTotal => originalTotal ?? total;

  /// What the customer still owes on this sale: the ONE place it is worked out.
  ///
  /// The server sends [total] and [amountPaid] with refunds already taken off
  /// both, so what was returned on account has to come off as well. Without it
  /// a customer who brought unpaid goods back was still asked for them.
  double get balanceDue {
    final owed = round2(total - amountPaid - returnedOnAccount);
    return owed <= 0.005 ? 0 : owed;
  }

  /// Every payment ever taken on the sale. [amountPaid] drops when goods come
  /// back, so two copies of a sale are compared on this.
  double get paidBeforeRefunds => round2(amountPaid + totalRefunded);

  Sale copyWith({
    String? customerName,
    double? total,
    double? amountPaid,
    String? paymentStatus,
    List<Payment>? payments,
  }) => Sale(
        transactionId: transactionId,
        timestamp: timestamp,
        cart: cart,
        subtotal: subtotal,
        tax: tax,
        discount: discount,
        total: total ?? this.total,
        amountPaid: amountPaid ?? this.amountPaid,
        paymentStatus: paymentStatus ?? this.paymentStatus,
        storeCreditUsed: storeCreditUsed,
        customerId: customerId,
        customerName: customerName ?? this.customerName,
        customerPhone: customerPhone,
        cashReceived: cashReceived,
        changeDue: changeDue,
        dueDate: dueDate,
        payments: payments ?? this.payments,
        channel: channel,
        attendedBy: attendedBy,
        tabLabel: tabLabel,
        overrideId: overrideId,
        soldBy: soldBy,
        deliveryFee: deliveryFee,
        totalRefunded: totalRefunded,
        returnedOnAccount: returnedOnAccount,
        originalTotal: originalTotal,
        taxBreakdown: taxBreakdown,
      );

  Map<String, dynamic> toJson() => {
        'transactionId': transactionId,
        'timestamp': timestamp,
        'cart': cart.map((e) => e.toJson()).toList(),
        'subtotal': subtotal,
        'tax': tax,
        'discount': discount,
        'total': total,
        'amountPaid': amountPaid,
        'paymentStatus': paymentStatus,
        'storeCreditUsed': storeCreditUsed,
        if (customerId != null) 'customerId': customerId,
        if (customerName != null) 'customerName': customerName,
        if (customerPhone != null) 'customerPhone': customerPhone,
        if (cashReceived != null) 'cashReceived': cashReceived,
        if (changeDue != null) 'changeDue': changeDue,
        if (dueDate != null) 'dueDate': dueDate,
        'payments': payments.map((e) => e.toJson()).toList(),
        'channel': channel,
        // Only when known, so the body a new sale POSTs is unchanged — the
        // server stamps this itself from the authenticated user.
        if (attendedBy != null) 'attendedBy': attendedBy,
        if (tabLabel != null) 'tabLabel': tabLabel,
        // Spent on arrival. A queued sale carries it so the approval a manager
        // gave at the counter is still the one the server checks, however long
        // the sale sat waiting for a connection.
        if (overrideId != null) 'overrideId': overrideId,
        if (soldBy != null) 'soldBy': soldBy,
        // Kept on the local copy so a reprint shows the same tax split the
        // original receipt did, and so a refund against a sale this till
        // raised offline is priced at the rate it was CHARGED at rather than
        // falling back to whatever the store charges today.
        if (taxBreakdown != null)
          'taxBreakdown': [
            for (final row in taxBreakdown!)
              {
                'taxClass': row.taxClass,
                'ratePct': row.ratePct,
                'net': row.net,
                'tax': row.tax,
              },
          ],
        // Kept on the local copy: without them a saved sale forgot what had
        // gone back, and the next return on it was quoted from the wrong total.
        // Absent on a sale nothing has come back on, which is every new one.
        if (deliveryFee > 0) 'deliveryFee': deliveryFee,
        if (originalTotal != null) 'originalTotal': originalTotal,
        if (totalRefunded > 0) ...{
          'totalRefunded': totalRefunded,
          'returnedOnAccount': returnedOnAccount,
        },
        'refundStatus': totalRefunded <= 0
            ? 'none'
            : totalRefunded >= chargedTotal + storeCreditUsed - 0.01
                ? 'fully_refunded'
                : 'partially_refunded',
      };
}
