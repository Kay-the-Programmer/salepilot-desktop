import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/theme.dart';
import '../../../data/models/sale.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';
import '../cart_controller.dart';
import '../../../shared/app_ui.dart';

class CartPanel extends ConsumerWidget {
  const CartPanel({super.key, required this.settings});
  final StoreSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider);

    if (cart.items.isEmpty) {
      return const Expanded(
        child: EmptyState(
          icon: Symbols.shopping_cart_rounded,
          title: 'Cart is empty',
          message: 'Scan, search, or tap a product to add it.',
        ),
      );
    }

    return Expanded(
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: AppTokens.s3, vertical: AppTokens.s1),
        itemCount: cart.items.length,
        itemBuilder: (context, i) => _CartItemRow(item: cart.items[i], settings: settings),
      ),
    );
  }
}

class _CartItemRow extends ConsumerWidget {
  const _CartItemRow({required this.item, required this.settings});
  final CartItem item;
  final StoreSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final ctrl = ref.read(cartProvider.notifier);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                const SizedBox(height: 1),
                Text(
                  item.soldAs != null
                      ? '${item.soldAs} · avg ${formatCurrency(item.price, settings)}'
                      : '${formatCurrency(item.price, settings)} ea',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          _QtyStepper(
            value: item.quantity,
            isWeighed: item.isWeighed,
            onDec: () => ctrl.decrement(item.productId, line: item),
            onInc: () => ctrl.increment(item.productId, line: item),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 72,
            child: Text(
              formatCurrency(item.lineTotal, settings),
              textAlign: TextAlign.end,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 14,
                color: scheme.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Symbols.close_rounded, size: 18),
            tooltip: 'Remove ${item.name}',
            padding: EdgeInsets.zero,
            style: IconButton.styleFrom(
              minimumSize: const Size(32, 40),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            constraints: const BoxConstraints(minWidth: 32, minHeight: 40),
            onPressed: () => ctrl.remove(item.productId, line: item),
          ),
        ],
      ),
    );
  }
}

class _QtyStepper extends StatelessWidget {
  const _QtyStepper({
    required this.value,
    required this.isWeighed,
    required this.onDec,
    required this.onInc,
  });

  final double value;
  final bool isWeighed;
  final VoidCallback onDec;
  final VoidCallback onInc;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppTokens.radiusFull),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _stepperButton(scheme, Symbols.remove_rounded, 'One less', onDec),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 20),
            child: Text(
              formatQuantity(value, isWeighed: isWeighed),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          _stepperButton(scheme, Symbols.add_rounded, 'One more', onInc),
        ],
      ),
    );
  }

  Widget _stepperButton(ColorScheme scheme, IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 32,
          height: 36,
          child: Icon(icon, size: 18, color: scheme.onSurface),
        ),
      ),
    );
  }
}