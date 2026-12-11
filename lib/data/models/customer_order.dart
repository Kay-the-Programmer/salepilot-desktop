/// Orders customers send in themselves, by scanning the code on their table.
///
/// Mirrors the server's /qr-ordering shapes, which the web app and the phone
/// app read too: one wire format, so a venue running a desktop till and a
/// phone behind the bar sees the same queue, the same offers and the same
/// members.
///
/// Line `name` and `price` are SNAPSHOTS taken when the customer tapped Send,
/// exactly like a bill's lines: the figure they were shown is the figure they
/// are charged, whatever the menu says an hour later.
class CustomerOrderItem {
  CustomerOrderItem({
    required this.id,
    required this.name,
    required this.price,
    required this.quantity,
    this.productId,
    this.sku,
    this.costPrice,
    this.unitOfMeasure,
    this.taxClass,
    this.trackStock = true,
    this.note,
  });

  final String id;
  final String? productId;
  final String name;
  final String? sku;
  final double price;
  final double? costPrice;
  final double quantity;
  final String? unitOfMeasure;
  final String? taxClass;
  final bool trackStock;
  final String? note;

  double get lineTotal => price * quantity;

  static double _d(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  factory CustomerOrderItem.fromJson(Map<String, dynamic> json) => CustomerOrderItem(
        id: (json['id'] ?? '').toString(),
        productId: json['productId']?.toString(),
        name: (json['name'] ?? '').toString(),
        sku: json['sku']?.toString(),
        price: _d(json['price']),
        costPrice: json['costPrice'] == null ? null : _d(json['costPrice']),
        quantity: _d(json['quantity']),
        unitOfMeasure: json['unitOfMeasure']?.toString(),
        taxClass: json['taxClass']?.toString(),
        trackStock: json['trackStock'] != false,
        note: json['note']?.toString(),
      );
}

/// One order from one table.
///
/// `status` is the whole life of it: pending (waiting for the till), accepted
/// (a till has taken it), fulfilled (sold, against `saleId`), rejected (the
/// till said no, with a reason the customer reads) or cancelled.
class CustomerOrder {
  CustomerOrder({
    required this.id,
    required this.tableLabel,
    required this.status,
    required this.items,
    required this.itemCount,
    required this.menuTotal,
    required this.offerDiscount,
    required this.estimatedTotal,
    this.note,
    this.offerLabel,
    this.offerDiscountPercent,
    this.placedAt,
    this.acceptedAt,
    this.tabId,
    this.saleId,
    this.decidedReason,
    this.customerId,
    this.customerName,
    this.customerPhone,
  });

  final String id;
  final String tableLabel;
  final String status;
  final String? note;
  final List<CustomerOrderItem> items;
  final double itemCount;

  /// The venue's own prices, before the member's reward.
  final double menuTotal;

  /// What the reward takes off. Frozen when the order was sent: a birthday
  /// that passed overnight does not take the discount back off a table that
  /// was promised it.
  final double offerDiscount;
  final double estimatedTotal;
  final String? offerLabel;
  final double? offerDiscountPercent;

  final String? placedAt;
  final String? acceptedAt;
  final String? tabId;
  final String? saleId;
  final String? decidedReason;

  /// The member — an ordinary customer record, so the sale that settles this
  /// order earns them their points in the usual way.
  final String? customerId;
  final String? customerName;
  final String? customerPhone;

  bool get isPending => status == 'pending';
  bool get isAccepted => status == 'accepted';
  bool get isOnBill => (tabId ?? '').isNotEmpty;

  static double _d(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  factory CustomerOrder.fromJson(Map<String, dynamic> json) {
    final raw = json['items'];
    return CustomerOrder(
      id: (json['id'] ?? '').toString(),
      tableLabel: (json['tableLabel'] ?? '').toString(),
      status: (json['status'] ?? 'pending').toString(),
      note: json['note']?.toString(),
      items: raw is List
          ? raw
              .map((e) => CustomerOrderItem.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList()
          : const [],
      itemCount: _d(json['itemCount']),
      menuTotal: _d(json['menuTotal']),
      offerDiscount: _d(json['offerDiscount']),
      estimatedTotal: _d(json['estimatedTotal']),
      offerLabel: json['offerLabel']?.toString(),
      offerDiscountPercent:
          json['offerDiscountPercent'] == null ? null : _d(json['offerDiscountPercent']),
      placedAt: json['placedAt']?.toString(),
      acceptedAt: json['acceptedAt']?.toString(),
      tabId: json['tabId']?.toString(),
      saleId: json['saleId']?.toString(),
      decidedReason: json['decidedReason']?.toString(),
      customerId: json['customerId']?.toString(),
      customerName: json['customerName']?.toString(),
      customerPhone: json['customerPhone']?.toString(),
    );
  }
}

/// A printed code — one per table, or one for the whole room.
///
/// `url` is built by the server, so every client points customers at the same
/// address and a venue cannot end up with posters that disagree.
class QrOrderCode {
  QrOrderCode({
    required this.id,
    required this.label,
    required this.token,
    required this.url,
    required this.active,
    this.scanCount = 0,
    this.lastScannedAt,
    this.createdAt,
  });

  final String id;
  final String label;
  final String token;
  final String url;
  final bool active;
  final int scanCount;
  final String? lastScannedAt;
  final String? createdAt;

  factory QrOrderCode.fromJson(Map<String, dynamic> json) => QrOrderCode(
        id: (json['id'] ?? '').toString(),
        label: (json['label'] ?? '').toString(),
        token: (json['token'] ?? '').toString(),
        url: (json['url'] ?? '').toString(),
        active: json['active'] == true,
        scanCount: int.tryParse('${json['scanCount'] ?? 0}') ?? 0,
        lastScannedAt: json['lastScannedAt']?.toString(),
        createdAt: json['createdAt']?.toString(),
      );
}

/// The switch, and the birthday reward behind it.
class QrOrderSettings {
  QrOrderSettings({
    this.enabled = false,
    this.welcomeMessage,
    this.showPoints = true,
    this.birthdayDiscountPercent = 10,
    this.birthdayWindowDays = 7,
  });

  final bool enabled;
  final String? welcomeMessage;
  final bool showPoints;
  final double birthdayDiscountPercent;
  final int birthdayWindowDays;

  QrOrderSettings copyWith({
    bool? enabled,
    String? welcomeMessage,
    bool? showPoints,
    double? birthdayDiscountPercent,
    int? birthdayWindowDays,
  }) =>
      QrOrderSettings(
        enabled: enabled ?? this.enabled,
        welcomeMessage: welcomeMessage ?? this.welcomeMessage,
        showPoints: showPoints ?? this.showPoints,
        birthdayDiscountPercent: birthdayDiscountPercent ?? this.birthdayDiscountPercent,
        birthdayWindowDays: birthdayWindowDays ?? this.birthdayWindowDays,
      );

  static double _d(dynamic v, double fallback) {
    if (v == null) return fallback;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? fallback;
  }

  factory QrOrderSettings.fromJson(Map<String, dynamic> json) => QrOrderSettings(
        enabled: json['enabled'] == true,
        welcomeMessage: json['welcomeMessage']?.toString(),
        showPoints: json['showPoints'] != false,
        birthdayDiscountPercent: _d(json['birthdayDiscountPercent'], 10),
        birthdayWindowDays: int.tryParse('${json['birthdayWindowDays'] ?? 7}') ?? 7,
      );
}

/// Something on offer, shown to every member who scans in. An announcement,
/// not a discount: only the birthday reward comes off an order by itself.
class StorePromotion {
  StorePromotion({
    required this.id,
    required this.title,
    required this.active,
    this.body,
    this.discountPercent,
    this.endsAt,
    this.notifiedAt,
    this.notifiedCount = 0,
  });

  final String id;
  final String title;
  final String? body;
  final double? discountPercent;
  final bool active;
  final String? endsAt;
  final String? notifiedAt;
  final int notifiedCount;

  factory StorePromotion.fromJson(Map<String, dynamic> json) => StorePromotion(
        id: (json['id'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        body: json['body']?.toString(),
        discountPercent: json['discountPercent'] == null
            ? null
            : double.tryParse('${json['discountPercent']}'),
        active: json['active'] == true,
        endsAt: json['endsAt']?.toString(),
        notifiedAt: json['notifiedAt']?.toString(),
        notifiedCount: int.tryParse('${json['notifiedCount'] ?? 0}') ?? 0,
      );
}

/// A member: an ordinary customer who joined at a table, with the points the
/// till has already given them.
class QrMember {
  QrMember({
    required this.id,
    required this.name,
    required this.points,
    required this.orders,
    this.phone,
    this.birthMonth,
    this.birthDay,
    this.marketingOptIn = false,
    this.memberSince,
  });

  final String id;
  final String name;
  final String? phone;
  final int? birthMonth;
  final int? birthDay;
  final bool marketingOptIn;
  final String? memberSince;
  final int points;
  final int orders;

  /// "3 Dec", or empty when they did not give one.
  String get birthday {
    final m = birthMonth, d = birthDay;
    if (m == null || d == null || m < 1 || m > 12) return '';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '$d ${months[m - 1]}';
  }

  factory QrMember.fromJson(Map<String, dynamic> json) => QrMember(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        phone: json['phone']?.toString(),
        birthMonth: int.tryParse('${json['birthMonth'] ?? ''}'),
        birthDay: int.tryParse('${json['birthDay'] ?? ''}'),
        marketingOptIn: json['marketingOptIn'] == true,
        memberSince: json['memberSince']?.toString(),
        points: int.tryParse('${json['points'] ?? 0}') ?? 0,
        orders: int.tryParse('${json['orders'] ?? 0}') ?? 0,
      );
}
