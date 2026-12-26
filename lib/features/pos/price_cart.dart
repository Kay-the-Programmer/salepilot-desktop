import '../../core/pricing/wholesale_pricing.dart';
import '../../data/models/product.dart';
import '../../data/models/sale.dart';

/// The cart at the prices this customer gets for these quantities. Mirrors
/// the web till's `components/sales/till/priceCart.ts` and the phone's
/// `features/sales/domain/price_cart.dart`.
///
/// Only lines rung up here are priced again. A line off an open bill has no
/// `listPrice`: its price was agreed when it was ordered.
List<CartItem> priceCart(
  List<CartItem> cart,
  Map<String, Product> products, {
  required bool enabled,
  required bool buyer,
}) {
  var changed = false;
  final next = [
    for (final line in cart)
      () {
        final list = line.listPrice;
        if (list == null) return line;
        final product = enabled ? products[line.productId] : null;
        final p = priceLine(
          list,
          wholesalePrice: product?.wholesalePrice,
          priceTiers: product?.priceTiers,
          sellPacks: product?.sellPacks,
          quantity: line.quantity,
          wholesaleCustomer: buyer,
        );
        if (line.price == p.unitPrice && line.soldAs == p.soldAs && line.priceReason == p.reason) {
          return line;
        }
        changed = true;
        return line.copyWith(price: p.unitPrice, soldAs: p.soldAs, priceReason: p.reason, clearPricing: true);
      }(),
  ];
  return changed ? next : cart;
}

/// The product and pack a scanned or typed code belongs to, if it is on a
/// pack (a carton's own barcode).
({Product product, SellPack pack})? packForCode(Iterable<Product> products, String code) {
  final wanted = code.trim().toLowerCase();
  if (wanted.isEmpty) return null;
  for (final product in products) {
    if (!product.isActive || product.sellPacks.isEmpty) continue;
    for (final pack in cleanPacks(product.sellPacks)) {
      if (pack.barcode?.toLowerCase() == wanted) return (product: product, pack: pack);
    }
  }
  return null;
}
