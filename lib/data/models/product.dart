import 'dart:convert';

import '../../core/tax/tax_engine.dart';

class Product {
  Product({
    required this.id,
    required this.name,
    required this.sku,
    required this.price,
    required this.stock,
    required this.status,
    this.description = '',
    this.barcode,
    this.categoryId,
    this.costPrice,
    this.unitOfMeasure = 'unit',
    this.imageUrls = const [],
    this.brand,
    this.reorderPoint,
    this.unitsPerBox,
    this.boxCost,
    this.trackStock = true,
    this.itemKind,
    String taxClass = 'standard',
    this.updatedAt,
    this.wholesalePrice,
    this.priceTiers = const [],
    this.sellPacks = const [],
    this.variantGroupId,
  }) : taxClass = normalizeTaxClass(taxClass);

  final String id;
  final String name;
  final String sku;
  final String? barcode;
  final String? categoryId;
  final double price;
  final double? costPrice;
  final double stock;
  final String status; // 'active' | 'archived'
  final String description;
  final String unitOfMeasure; // 'unit' | 'kg'
  final List<String> imageUrls;
  final String? brand;
  final double? reorderPoint;
  /// How many sellable units make up one received box/carton (for the
  /// "receive shipment" flow). Null when never configured.
  final int? unitsPerBox;
  /// Cost of one box/carton, used to derive per-unit cost on receiving.
  final double? boxCost;

  /// Does this item hold stock?
  ///
  /// False for a restaurant's made-to-order food. Nothing to count means the
  /// till must never refuse the sale on stock grounds, and the server will not
  /// decrement anything when the sale lands. Defaults to true, so every
  /// product that predates the field keeps counting.
  final bool trackStock;

  /// What the item is: 'stock', 'made_to_order', 'ingredient' or 'room'. Null
  /// from a server, or a cached row, older than item kinds.
  final String? itemKind;

  /// May be rung up at the till on its own. An ingredient is bought and
  /// counted, so it stays in Stock, but the server refuses to sell it — and a
  /// refusal that arrives when an offline sale syncs is far too late.
  bool get sellsAtTill => itemKind != 'ingredient' && itemKind != 'room';

  /// How this product is taxed: 'standard', 'zero' or 'exempt'.
  ///
  /// Zero-rated and exempt both attract no tax but are reported differently on
  /// a VAT return, so they are kept apart rather than collapsed into one
  /// "untaxed". Anything unrecognised is read as standard — the safe default is
  /// to charge tax and be corrected, not to under-collect silently.
  final String taxClass;
  final String? updatedAt;

  /// What a wholesale buyer pays for one, when set. See
  /// `core/pricing/wholesale_pricing.dart`.
  final double? wholesalePrice;

  /// Quantity breaks, as the server stores them: `[{minQty, price}]`.
  final List<Map<String, dynamic>> priceTiers;

  /// Packs it sells in: `[{name, units, price, barcode}]`.
  final List<Map<String, dynamic>> sellPacks;

  /// Shared by the sizes and colours of one thing, which may share a name.
  final String? variantGroupId;

  bool get isActive => status == 'active';
  bool get isWeighed => unitOfMeasure == 'kg';
  double get step => isWeighed ? 0.1 : 1.0;

  Product copyWith({
    String? id,
    String? name,
    String? sku,
    String? barcode,
    String? categoryId,
    double? price,
    double? costPrice,
    double? stock,
    String? status,
    String? description,
    String? unitOfMeasure,
    List<String>? imageUrls,
    String? brand,
    double? reorderPoint,
    int? unitsPerBox,
    double? boxCost,
    bool? trackStock,
    String? itemKind,
    String? taxClass,
    String? updatedAt,
    double? wholesalePrice,
    List<Map<String, dynamic>>? priceTiers,
    List<Map<String, dynamic>>? sellPacks,
    String? variantGroupId,
  }) {
    return Product(
      id: id ?? this.id,
      name: name ?? this.name,
      sku: sku ?? this.sku,
      barcode: barcode ?? this.barcode,
      categoryId: categoryId ?? this.categoryId,
      price: price ?? this.price,
      costPrice: costPrice ?? this.costPrice,
      stock: stock ?? this.stock,
      status: status ?? this.status,
      description: description ?? this.description,
      unitOfMeasure: unitOfMeasure ?? this.unitOfMeasure,
      imageUrls: imageUrls ?? this.imageUrls,
      brand: brand ?? this.brand,
      reorderPoint: reorderPoint ?? this.reorderPoint,
      unitsPerBox: unitsPerBox ?? this.unitsPerBox,
      boxCost: boxCost ?? this.boxCost,
      trackStock: trackStock ?? this.trackStock,
      itemKind: itemKind ?? this.itemKind,
      taxClass: taxClass ?? this.taxClass,
      updatedAt: updatedAt ?? this.updatedAt,
      wholesalePrice: wholesalePrice ?? this.wholesalePrice,
      priceTiers: priceTiers ?? this.priceTiers,
      sellPacks: sellPacks ?? this.sellPacks,
      variantGroupId: variantGroupId ?? this.variantGroupId,
    );
  }

  static double _toDouble(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  static double? _toDoubleOrNull(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString());
  }

  /// A flag as JSON actually arrives: a bool, or the string "false"/"0".
  static bool _toBool(dynamic v, bool fallback) {
    if (v == null) return fallback;
    if (v is bool) return v;
    final s = v.toString().trim().toLowerCase();
    if (s == 'false' || s == '0' || s == 'no') return false;
    if (s == 'true' || s == '1' || s == 'yes') return true;
    return fallback;
  }

  static int? _toIntOrNull(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString());
  }

  factory Product.fromJson(Map<String, dynamic> json) {
    final imgs = json['imageUrls'];
    return Product(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      sku: (json['sku'] ?? '').toString(),
      barcode: json['barcode']?.toString(),
      categoryId: json['categoryId']?.toString(),
      price: _toDouble(json['price']),
      costPrice: _toDoubleOrNull(json['costPrice']),
      stock: _toDouble(json['stock']),
      status: (json['status'] ?? 'active').toString(),
      description: (json['description'] ?? '').toString(),
      unitOfMeasure: (json['unitOfMeasure'] ?? 'unit').toString(),
      imageUrls: imgs is List ? imgs.map((e) => e.toString()).toList() : const [],
      brand: json['brand']?.toString(),
      reorderPoint: _toDoubleOrNull(json['reorderPoint']),
      // Server contract calls these unitsPerCarton / cartonPrice; the old
      // desktop-only keys are kept as fallbacks for locally cached JSON.
      unitsPerBox: _toIntOrNull(json['unitsPerCarton'] ?? json['unitsPerBox']),
      boxCost: _toDoubleOrNull(json['cartonPrice'] ?? json['boxCost']),
      // Absent means tracked. A till talking to a server that predates the
      // field must not quietly switch stock control off for the whole catalog.
      trackStock: _toBool(json['trackStock'] ?? json['track_stock'], true),
      itemKind: (json['itemKind'] ?? json['item_kind'])?.toString(),
      taxClass: '${json['taxClass'] ?? json['tax_class'] ?? 'standard'}',
      updatedAt: json['updatedAt']?.toString(),
      wholesalePrice: () {
        final n = _toDoubleOrNull(json['wholesalePrice'] ?? json['wholesale_price']);
        return n != null && n > 0 ? n : null;
      }(),
      priceTiers: jsonRows(json['priceTiers'] ?? json['price_tiers']),
      sellPacks: jsonRows(json['sellPacks'] ?? json['sell_packs']),
      variantGroupId: json['variantGroupId']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'sku': sku,
        if (barcode != null) 'barcode': barcode,
        if (categoryId != null) 'categoryId': categoryId,
        'price': price,
        if (costPrice != null) 'costPrice': costPrice,
        'stock': stock,
        'status': status,
        'description': description,
        'unitOfMeasure': unitOfMeasure,
        'imageUrls': imageUrls,
        if (brand != null) 'brand': brand,
        if (reorderPoint != null) 'reorderPoint': reorderPoint,
        if (unitsPerBox != null) 'unitsPerCarton': unitsPerBox,
        if (boxCost != null) 'cartonPrice': boxCost,
        'trackStock': trackStock,
        if (itemKind != null) 'itemKind': itemKind,
        'taxClass': taxClass,
        if (updatedAt != null) 'updatedAt': updatedAt,
        // Only what is set: the server reads a null wholesale price as "clear it".
        if (wholesalePrice != null) 'wholesalePrice': wholesalePrice,
        if (priceTiers.isNotEmpty) 'priceTiers': priceTiers,
        if (sellPacks.isNotEmpty) 'sellPacks': sellPacks,
        if (variantGroupId != null) 'variantGroupId': variantGroupId,
      };

  /// A list of JSON objects as it arrives: a list, or a JSON string of one.
  static List<Map<String, dynamic>> jsonRows(dynamic raw) {
    if (raw is String) {
      try {
        raw = jsonDecode(raw);
      } catch (_) {
        return const [];
      }
    }
    if (raw is! List) return const [];
    return [for (final r in raw) if (r is Map) Map<String, dynamic>.from(r)];
  }
}
