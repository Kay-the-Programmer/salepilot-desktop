/// The reorder rule — when a product is "low", and how much to buy.
///
/// A port of `s-back/src/services/reorder.ts`, which the web client mirrors in
/// `components/purchase-orders/poModel.ts`. Kept byte-identical to the desktop
/// copy of this file, and deliberately written against plain numbers rather
/// than a Product type so it can be: the two Flutter apps have different
/// Product classes and the same rule.
///
/// The server's comment records that web and the server used to disagree about
/// this and that it was unified on purpose. The Flutter clients were never
/// brought along, and had drifted further than that:
///
///  * **Desktop** compared `reorderPoint != null && stock <= reorderPoint` in
///    six places, so a product with no reorder point of its own was NEVER low,
///    whatever the shop had set as its default.
///  * **Android** compared `stock <= lowStockThreshold`, a per-product field
///    read from a key the server has no column for — `low_stock_threshold`
///    lives on `store_settings`, not on `products` — so it was always the
///    hard-coded 5, and the "low stock level" box in the product editor wrote
///    a value nothing ever read.
///
/// Both told a shopkeeper "low stock" on one screen and "nothing to reorder"
/// on the next.
library;

/// Used when neither the product nor the store sets a threshold.
const double fallbackThreshold = 5;

/// A number off the wire, however it arrived. Mirrors the server's
/// `Number(x) || 0`: a blank, a null, a NaN and rubbish all read as 0.
double _num(Object? value) {
  if (value is num) return value.isFinite ? value.toDouble() : 0;
  final parsed = double.tryParse('${value ?? ''}'.trim());
  return parsed != null && parsed.isFinite ? parsed : 0;
}

/// The product's own reorder point, else the store's low-stock threshold,
/// else [fallbackThreshold].
///
/// Note `> 0`, not `!= null`: a reorder point of 0 means "not set", which is
/// how the server reads it, and the shop's own default must then apply. The
/// web inventory list gets this wrong in the other direction with
/// `reorderPoint ?? storeThreshold ?? 0` — see C1 in CLIENT_PARITY_PLAN.md.
double thresholdFor(Object? reorderPoint, Object? storeThreshold) {
  final point = _num(reorderPoint);
  if (point > 0) return point;
  final store = _num(storeThreshold);
  return store > 0 ? store : fallbackThreshold;
}

/// At or below its threshold.
bool isLow({
  required Object? stock,
  required Object? reorderPoint,
  required Object? storeThreshold,
}) {
  return _num(stock) <= thresholdFor(reorderPoint, storeThreshold);
}

/// How much to buy: enough to reach twice the threshold (or the threshold plus
/// safety stock, if that is more). Topping up only to the threshold left the
/// product "low" again after its very next sale.
///
/// Whole units are rounded up to full cartons when the product has a carton
/// size, because that is how suppliers sell them. Weighed goods keep two
/// decimals. Never less than one.
double reorderQuantity({
  required Object? stock,
  required Object? reorderPoint,
  required Object? storeThreshold,
  Object? safetyStock,
  Object? unitsPerCarton,
  String? unitOfMeasure,
}) {
  final threshold = thresholdFor(reorderPoint, storeThreshold);
  final target = _max(threshold * 2, threshold + _num(safetyStock));
  final need = target - _num(stock);

  if (unitOfMeasure == 'kg') {
    return _max(0.01, (need * 100).ceil() / 100);
  }

  var quantity = _max(1, need.ceil().toDouble());
  final carton = _num(unitsPerCarton).floor();
  if (carton > 1) {
    quantity = (quantity / carton).ceil() * carton.toDouble();
  }
  return quantity;
}

double _max(double a, double b) => a > b ? a : b;
