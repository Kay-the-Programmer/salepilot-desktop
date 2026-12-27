import '../../core/tax/refund.dart';
import '../../data/models/sale.dart';
import '../../data/models/store_settings.dart';

/// What a return off [sale] is worth, as the server will work it out.
///
/// One function, used by both the return dialog and the exchange dialog. They
/// must agree: a customer handing goods back must not be quoted one figure for
/// a refund and a different one for a swap, and an exchange posts a real return
/// which the server prices exactly as it prices a refund.
///
/// It exists as its own function rather than inline in each dialog because the
/// mapping is where a mistake hides — reading the sale's total where its
/// subtotal was meant, or its tax where the breakdown was meant, is invisible
/// in a dialog and obvious in a test.
RefundResult refundQuoteFor(
  Sale sale,
  Map<String, double> selectedQuantities,
  StoreSettings settings,
) {
  return refundForSale(
    soldLines: [
      for (final item in sale.cart)
        SoldLine(
          productId: item.productId,
          // As entered on the sale — inclusive of tax or not, which the rule
          // works out from the sale's own figures.
          price: item.price,
          quantity: item.quantity,
          returned: item.returnedQuantity,
          taxClass: item.taxClass,
        ),
    ],
    returnedQuantities: selectedQuantities,
    saleSubtotal: sale.subtotal,
    // The charged total, NOT `sale.total` — which the server has already had
    // refunds netted out of. Passing that would take prior refunds off twice
    // (once inside the total, once as alreadyRefunded) and quote a second
    // return too low.
    saleTotal: sale.chargedTotal,
    storeCreditUsed: sale.storeCreditUsed,
    deliveryFee: sale.deliveryFee,
    alreadyRefunded: sale.totalRefunded,
    taxBreakdown: sale.taxBreakdown,
    // Only a fallback: a sale carrying its own breakdown is refunded at the
    // rate it was charged, not at whatever the store charges today.
    storeRatePct: settings.taxRate,
  );
}
