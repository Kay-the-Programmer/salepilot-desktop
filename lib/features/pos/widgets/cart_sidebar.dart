import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/theme.dart';
import '../../../data/models/customer.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';
import '../cart_controller.dart';
import 'cart_panel.dart';
import 'checkout_panel.dart';
import 'customer_capture_dialog.dart';

/// Smallest window width that still fits a catalog *and* a cart side by side.
/// Exposed for the POS layout + its tests.
const double twoPaneMinWidth = 900;

/// The cart sidebar's own limits. Below [cartMinWidth] the item rows (name,
/// qty stepper, line total) start truncating, so the sidebar never goes there —
/// it becomes a slide-over instead.
const double cartMinWidth = 320;
const double cartMaxWidth = 420;

/// The current sale: header, scrollable item list, and the checkout block.
///
/// Used both as the inline sidebar on wide windows and as the contents of the
/// end drawer on narrow ones, so a cashier sees exactly the same sale either
/// way. The checkout block is capped and scrolls internally, so on short
/// windows the item list can't push the Charge button off-screen.
class CartSidebar extends StatelessWidget {
  const CartSidebar({
    super.key,
    required this.settings,
    required this.customers,
    required this.busy,
    required this.onHold,
    required this.onCharge,
    required this.onInvoice,
    this.onClose,
    this.cashFocusNode,
    this.onSaveToBill,
    this.activeBillLabel,
    this.onClear,
  });

  final StoreSettings settings;
  final List<Customer> customers;
  final bool busy;
  final VoidCallback onHold;
  final VoidCallback onCharge;

  /// Complete as an unpaid invoice on the customer's account. Answers true only
  /// if the invoice was raised — see [CheckoutPanel.onInvoice].
  final Future<bool> Function() onInvoice;

  /// Passed through to the checkout panel's cash field — see [CheckoutPanel].
  final FocusNode? cashFocusNode;

  /// Set when shown as a drawer — renders the close affordance.
  final VoidCallback? onClose;

  /// Hospitality only — see CheckoutPanel.onSaveToBill.
  final VoidCallback? onSaveToBill;
  final String? activeBillLabel;

  /// Empty the basket. The till passes its own, which also hands back any
  /// table orders in it; on its own the sidebar just clears the cart.
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Leave at least a third of the column for the items themselves; the
        // checkout block scrolls within whatever is left.
        final checkoutMax = constraints.maxHeight.isFinite ? constraints.maxHeight * 0.62 : double.infinity;
        return Column(
          children: [
            _OrderHeader(onClose: onClose, onClear: onClear, customers: customers),
            CartPanel(settings: settings),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: checkoutMax),
              child: CheckoutPanel(
                settings: settings,
                customers: customers,
                busy: busy,
                cashFocusNode: cashFocusNode,
                onHold: onHold,
                onInvoice: onInvoice,
                onCharge: onCharge,
                onSaveToBill: onSaveToBill,
                activeBillLabel: activeBillLabel,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Bottom bar shown instead of the sidebar on narrow windows: the running total
/// stays visible while the cashier works the catalog, and tapping it opens the
/// full cart.
class CartBar extends ConsumerWidget {
  const CartBar({super.key, required this.settings, required this.onOpen});

  final StoreSettings settings;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider);
    final scheme = Theme.of(context).colorScheme;
    final count = cart.items.fold<double>(0, (a, i) => a + i.quantity);
    final totals = cart.totals();

    return Material(
      color: scheme.surfaceContainerLowest,
      child: SafeArea(
        top: false,
        child: Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: AppTokens.s4),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: scheme.outlineVariant)),
          ),
          child: Row(
            children: [
              Icon(Symbols.shopping_cart_rounded, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                count == count.roundToDouble() ? count.toInt().toString() : count.toStringAsFixed(2),
                style: TextStyle(color: scheme.primary, fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: AppTokens.s2),
              Expanded(
                child: Text(
                  formatCurrency(totals.total, settings),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: AppTokens.s2),
              FilledButton(onPressed: onOpen, child: const Text('View cart')),
            ],
          ),
        ),
      ),
    );
  }
}

class _OrderHeader extends ConsumerWidget {
  const _OrderHeader({this.onClose, this.onClear, this.customers = const []});

  final VoidCallback? onClose;
  final VoidCallback? onClear;
  final List<Customer> customers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final cart = ref.watch(cartProvider);
    final count = cart.items.length;
    final customer = cart.customer;

    return Padding(
      padding: const EdgeInsets.fromLTRB(AppTokens.s4, AppTokens.s2, AppTokens.s2, AppTokens.s1),
      child: Row(
        children: [
          if (onClose != null)
            IconButton(icon: const Icon(Symbols.close_rounded), tooltip: 'Close cart', onPressed: onClose),
          // The title gives way first: the buttons beside it do things.
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    'Current sale',
                    style: Theme.of(context).textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (count > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text('$count', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 14)),
                  ),
              ],
            ),
          ),
          // Who the sale is for. Labelled rather than a bare glyph: taking a
          // customer's name and number is a thing the cashier has to be able
          // to find, and it is the one way into Customers from the till.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: TextButton.icon(
              icon: Icon(customer == null ? Symbols.person_add_rounded : Symbols.person_rounded, size: 20),
              label: Text(customer?.name ?? 'Customer', maxLines: 1, overflow: TextOverflow.ellipsis),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                foregroundColor: customer == null ? scheme.onSurfaceVariant : scheme.primary,
              ),
              onPressed: () => CustomerCaptureDialog.show(context, customers: customers),
            ),
          ),
          if (count > 0)
            IconButton(
              icon: const Icon(Symbols.delete_rounded),
              tooltip: 'Clear cart',
              onPressed: onClear ?? () => ref.read(cartProvider.notifier).clear(),
            ),
        ],
      ),
    );
  }
}
