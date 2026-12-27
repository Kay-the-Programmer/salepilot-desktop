/// Open bills (restaurants, bars, cafes).
///
/// Mirrors the server's /hospitality/tabs shape. Line `name` and `price` are
/// SNAPSHOTS taken when the item was ordered, not a live read of the product —
/// a menu reprice at seven o'clock must not rewrite the bill a table has been
/// drinking against since five.
class OpenTabItem {
  OpenTabItem({
    required this.id,
    required this.name,
    required this.price,
    required this.quantity,
    this.productId,
    this.sku,
    this.costPrice,
    this.unitOfMeasure = 'unit',
    this.taxClass,
    this.trackStock = true,
  });

  final String id;
  final String? productId;
  final String name;
  final String? sku;
  final double price;
  final double? costPrice;
  final double quantity;
  final String unitOfMeasure;
  final String? taxClass;
  final bool trackStock;

  double get lineTotal => price * quantity;

  Map<String, dynamic> toJson() => {
        'id': id,
        'productId': productId,
        'name': name,
        'price': price,
        'quantity': quantity,
      };

  static double _d(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  factory OpenTabItem.fromJson(Map<String, dynamic> json) => OpenTabItem(
        id: (json['id'] ?? '').toString(),
        productId: json['productId']?.toString(),
        name: (json['name'] ?? '').toString(),
        sku: json['sku']?.toString(),
        price: _d(json['price']),
        costPrice: json['costPrice'] == null ? null : _d(json['costPrice']),
        quantity: _d(json['quantity']),
        unitOfMeasure: (json['unitOfMeasure'] ?? 'unit').toString(),
        taxClass: json['taxClass']?.toString(),
        trackStock: json['trackStock'] != false,
      );
}

/// A bill that stays open while a table keeps ordering.
///
/// `status` carries the concurrency: 'settling' means another till has claimed
/// this bill and is posting its sale, which is what stops two tills charging
/// one table twice.
class OpenTab {
  OpenTab({
    required this.id,
    required this.label,
    required this.status,
    required this.openedAt,
    required this.items,
    required this.itemCount,
    required this.subtotal,
    this.openedByName,
    this.note,
    this.saleId,
    this.customerId,
    this.customerName,
    this.offerLabel,
    this.offerDiscountPercent,
  });

  final String id;
  final String label;
  final String status; // open | settling | closed | void
  final String openedAt;
  final String? openedByName;
  final String? note;
  final String? saleId;

  /// Whose bill it is, when the table is a member who ordered from their own
  /// phone. Carried onto the sale so it earns them their points.
  final String? customerId;
  final String? customerName;

  /// A reward the customer has already been promised — "Birthday 10% off".
  /// The till applies it as the sale's discount, so the bill they are handed
  /// matches what their phone told them.
  final String? offerLabel;
  final double? offerDiscountPercent;
  final List<OpenTabItem> items;
  final double itemCount;

  /// Sum of the frozen line prices — a running figure for the bills list, not
  /// a quote. Discounts and tax are the sale's business and are computed
  /// server-side at payment.
  final double subtotal;

  /// Enough of it to go with a held sale and be found again.
  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'openedAt': openedAt,
        'items': [for (final i in items) i.toJson()],
      };

  /// How many of each thing, at each price, are on it.
  Map<String, double> get lines {
    final out = <String, double>{};
    for (final i in items) {
      out.update('${i.productId ?? ''}@${i.price}', (q) => q + i.quantity, ifAbsent: () => i.quantity);
    }
    return out;
  }

  /// What [cart] holds that is not on this bill yet, or null when something
  /// that is on the bill has been taken out of the cart.
  List<Map<String, dynamic>>? newIn(Iterable<({String productId, double quantity})> cart) {
    final had = <String, double>{};
    for (final i in items) {
      had.update(i.productId ?? '', (q) => q + i.quantity, ifAbsent: () => i.quantity);
    }
    final has = <String, double>{};
    for (final i in cart) {
      has.update(i.productId, (q) => q + i.quantity, ifAbsent: () => i.quantity);
    }
    if (had.entries.any((e) => (has[e.key] ?? 0) < e.value - 1e-6)) return null;
    return [
      for (final e in has.entries)
        if (e.value - (had[e.key] ?? 0) > 1e-6)
          {
            'productId': e.key,
            'quantity': ((e.value - (had[e.key] ?? 0)) * 1000).roundToDouble() / 1000,
          },
    ];
  }

  bool get isOpen => status == 'open';
  bool get isSettling => status == 'settling';

  static double _d(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  factory OpenTab.fromJson(Map<String, dynamic> json) {
    final raw = json['items'];
    return OpenTab(
      id: (json['id'] ?? '').toString(),
      label: (json['label'] ?? '').toString(),
      status: (json['status'] ?? 'open').toString(),
      openedAt: (json['openedAt'] ?? '').toString(),
      openedByName: json['openedByName']?.toString(),
      note: json['note']?.toString(),
      saleId: json['saleId']?.toString(),
      customerId: json['customerId']?.toString(),
      customerName: json['customerName']?.toString(),
      offerLabel: json['offerLabel']?.toString(),
      offerDiscountPercent:
          json['offerDiscountPercent'] == null ? null : _d(json['offerDiscountPercent']),
      items: raw is List
          ? raw.map((e) => OpenTabItem.fromJson(Map<String, dynamic>.from(e as Map))).toList()
          : const [],
      itemCount: _d(json['itemCount']),
      subtotal: _d(json['subtotal']),
    );
  }
}
