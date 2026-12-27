/// What the cost and stock sheets need from the app around them.
///
/// The sheets are the same file in both Flutter apps. How a change is saved is
/// not: the phone writes to the server and queues when it cannot, the till
/// writes to its own database first. Each app has one of these.
library;

import '../../../core/stock/product_checks.dart';

/// A new price or cost. Only what is set is sent.
class MoneyPatch {
  const MoneyPatch({this.price, this.cost, this.cratePrice, this.perCrate});
  final double? price;
  final double? cost;

  /// 0 clears it: the server keeps the old one when it is sent nothing.
  final double? cratePrice;
  final int? perCrate;

  CheckItem applyTo(CheckItem item) => item.copyWith(
    price: price,
    cost: cost,
    cratePrice: cratePrice,
    perCrate: perCrate?.toDouble(),
  );

  Map<String, dynamic> toJson() => {
    'price': ?price,
    'costPrice': ?cost,
    'cartonPrice': ?cratePrice,
    'unitsPerCarton': ?perCrate,
  };
}

class SuggestedPrice {
  const SuggestedPrice(this.price, this.margin, this.source);
  final double price;
  final double margin;

  /// 'category', 'store' or 'default'.
  final String source;

  static SuggestedPrice? fromJson(Object? json) {
    if (json is! Map) return null;
    final price = _num(json['price']);
    return price > 0
        ? SuggestedPrice(price, _num(json['margin']), '${json['source']}')
        : null;
  }

  /// Where the margin comes from, in the owner's words.
  String get why =>
      '${(margin * 100).round()}% margin, ${switch (source) {
        'category' => 'usual for this category',
        'store' => 'usual for your shop',
        _ => 'a common starting point',
      }}';
}

/// Past sales rung up at one cost.
class PastCostGroup {
  const PastCostGroup({
    required this.cost,
    required this.units,
    required this.sales,
    required this.revenue,
    this.from,
    this.to,
  });
  final double cost;
  final double units;
  final int sales;
  final double revenue;
  final DateTime? from;
  final DateTime? to;

  /// Sold at a loss on a cost that has since come down: almost certainly a
  /// typing mistake.
  bool isLoss(double currentCost) =>
      units > 0 && cost > currentCost && cost > revenue / units + 0.004;
}

class PastCosts {
  const PastCosts({
    required this.name,
    required this.price,
    required this.currentCost,
    required this.groups,
    this.closedSales = 0,
  });
  final String name;
  final double price;
  final double currentCost;
  final List<PastCostGroup> groups;

  /// Sales in a locked period, which stay as they are.
  final int closedSales;

  factory PastCosts.fromJson(Map<String, dynamic> json) => PastCosts(
    name: '${json['name'] ?? ''}',
    price: _num(json['price']),
    currentCost: _num(json['currentCost']),
    closedSales: _num(json['closedSales']).toInt(),
    groups: [
      for (final g in (json['groups'] as List? ?? const []).whereType<Map>())
        PastCostGroup(
          cost: _num(g['cost']),
          units: _num(g['units']),
          sales: _num(g['sales']).toInt(),
          revenue: _num(g['revenue']),
          from: DateTime.tryParse('${g['from']}')?.toLocal(),
          to: DateTime.tryParse('${g['to']}')?.toLocal(),
        ),
    ],
  );
}

/// A purchase order that is still waiting for this product.
class OpenOrder {
  const OpenOrder(this.id, this.label, this.outstanding);
  final String id;
  final String label;
  final double outstanding;

  /// The orders in a `/purchase-orders` answer still owed some of [productId].
  static List<OpenOrder> listFor(Object? json, String productId) {
    final rows = json is Map ? (json['data'] ?? json['orders']) : json;
    final out = <OpenOrder>[];
    for (final o in (rows is List ? rows : const []).whereType<Map>()) {
      if (o['status'] != 'ordered' && o['status'] != 'partially_received') {
        continue;
      }
      final items = o['items'];
      var left = 0.0;
      for (final i in (items is List ? items : const []).whereType<Map>()) {
        if ('${i['productId']}' != productId) continue;
        final due = _num(i['quantity']) - _num(i['receivedQuantity']);
        if (due > 0) left += due;
      }
      if (left <= 0) continue;
      final supplier = '${o['supplierName'] ?? ''}'.trim();
      final number = '${o['poNumber'] ?? 'Order'}';
      out.add(
        OpenOrder(
          '${o['id']}',
          supplier.isEmpty ? number : '$number · $supplier',
          left,
        ),
      );
    }
    return out;
  }
}

/// Something the person can act on, said as it should be read.
class DeskException implements Exception {
  const DeskException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Every method that writes throws a [DeskException] when nothing was saved,
/// and answers whether the change is only on this device so far.
abstract class StockDesk {
  String money(num amount);
  String get currencySymbol;

  /// Everything in the shop, archived included.
  List<CheckItem> get items;

  /// Problems somebody has said are right, and ones left for later. Kept on
  /// this device, per shop.
  Set<String> get okIssues;
  Set<String> get skippedIssues;
  void accept(Iterable<String> keys);
  void skip(String key);

  Future<bool> save(CheckItem item, MoneyPatch patch);

  /// What came in ([change] above zero) or went out, never a new total: a
  /// total worked out here would undo sales made on another till.
  Future<bool> move(
    CheckItem item,
    double change,
    String reason, {
    String? note,
  });

  /// What is on the shelf right now. The one move that is a total.
  Future<bool> count(CheckItem item, double counted);

  /// Keeps one of two and archives the other. Needs a connection. Each step
  /// sets a final value, so trying again after a failure finishes the job.
  Future<void> merge(CheckItem keep, CheckItem drop, double? counted);

  Future<List<OpenOrder>> openOrders(String productId);
  Future<void> receiveOrder(OpenOrder order, CheckItem item, double quantity);

  Future<SuggestedPrice?> priceForCost(double cost, String? categoryId);

  Future<PastCosts> pastCosts(String productId);
  Future<void> fixPastCosts(String productId, List<double> costs, double cost);

  /// A delivery can carry a note into this device's stock activity.
  bool get takesNotes;

  /// Something changed: read the lists again.
  void refresh();
}

double _num(Object? v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
