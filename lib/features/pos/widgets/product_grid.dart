import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/theme.dart';
import '../../../data/models/product.dart';
import '../../../core/reorder.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';
import '../cart_controller.dart';
import '../../../shared/app_ui.dart';

class ProductGrid extends ConsumerWidget {
  const ProductGrid({
    super.key,
    required this.products,
    required this.settings,
    required this.onProductTap,
  });

  final List<Product> products;
  final StoreSettings settings;
  final ValueChanged<Product> onProductTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (products.isEmpty) {
      return const EmptyState(
        icon: Symbols.search_off_rounded,
        title: 'No products found',
        message: 'Try a different search, or refresh to get the latest products.',
      );
    }

    final cart = ref.watch(cartProvider);
    final inCart = {for (final item in cart.items) item.productId: item.quantity};

    return GridView.builder(
      padding: const EdgeInsets.all(AppTokens.s4),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 200,
        mainAxisSpacing: AppTokens.s3,
        crossAxisSpacing: AppTokens.s3,
        childAspectRatio: 0.78,
      ),
      itemCount: products.length,
      itemBuilder: (context, i) {
        final p = products[i];
        return _ProductCard(
          product: p,
          settings: settings,
          quantityInCart: inCart[p.id],
          onTap: () => onProductTap(p),
        );
      },
    );
  }


}

class _ProductCard extends StatefulWidget {
  const _ProductCard({
    required this.product,
    required this.settings,
    required this.quantityInCart,
    required this.onTap,
  });

  final Product product;
  final StoreSettings settings;
  final double? quantityInCart;
  final VoidCallback onTap;

  @override
  State<_ProductCard> createState() => _ProductCardState();
}

class _ProductCardState extends State<_ProductCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final product = widget.product;
    // A made-to-order item (a restaurant's food) holds no stock, so it is
    // never low and never out: greying out the whole menu because a figure
    // nobody maintains reads zero would stop the kitchen selling what it is
    // plainly cooking.
    final counted = product.trackStock;
    final lowStock =
        counted &&
        isLow(
          stock: product.stock,
          reorderPoint: product.reorderPoint,
          storeThreshold: widget.settings.lowStockThreshold,
        );
    final outOfStock = counted && product.stock <= 0;
    final inCart = (widget.quantityInCart ?? 0) > 0;

    return MouseRegion(
      cursor: outOfStock ? SystemMouseCursors.forbidden : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: AppTokens.motionFast,
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: _hover && !outOfStock
              ? Color.alphaBlend(scheme.primary.withValues(alpha: 0.04), scheme.surfaceContainerLowest)
              : scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        ),
        // Drawn over the tile, so choosing it never nudges what is inside.
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          border: Border.all(
            color: inCart ? scheme.primary : scheme.outlineVariant,
            width: inCart ? 2 : 1,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: outOfStock ? null : widget.onTap,
            borderRadius: BorderRadius.circular(AppTokens.radiusLg),
            child: Padding(
              padding: const EdgeInsets.all(AppTokens.s3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Container(
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                            ),
                            child: product.imageUrls.isNotEmpty
                                ? ClipRRect(
                                    borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                                    child: Image.network(
                                      product.imageUrls.first,
                                      fit: BoxFit.cover,
                                      width: double.infinity,
                                      errorBuilder: (_, _, _) => Center(
                                        child: Icon(
                                          Symbols.image_rounded,
                                          color: scheme.outline,
                                          size: 28,
                                        ),
                                      ),
                                    ),
                                  )
                                : Center(
                                    child: Icon(
                                      Symbols.inventory_2_rounded,
                                      size: 32,
                                      color: scheme.outline,
                                    ),
                                  ),
                          ),
                        ),
                        if (inCart)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                              ),
                              child: Text(
                                formatQuantity(widget.quantityInCart!, isWeighed: product.isWeighed),
                                style: TextStyle(
                                  color: scheme.onPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        if (outOfStock)
                          Positioned.fill(
                            child: Container(
                              decoration: BoxDecoration(
                                color: scheme.surface.withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                              ),
                              alignment: Alignment.topLeft,
                              padding: const EdgeInsets.all(6),
                              child: StatusChip('Out of stock', color: scheme.error),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppTokens.s2),
                  Text(
                    product.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: AppTokens.s1),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        flex: 2,
                        child: Text(
                        formatCurrency(product.price, widget.settings),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: AppTokens.s1),
                      if (!outOfStock) Flexible(child: _stockLabel(scheme, product, lowStock)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// How many are left, in the quiet colour until it is worth noticing. A
  /// made-to-order item holds no stock, so it says that instead of a blank
  /// the cashier would wonder about.
  Widget _stockLabel(ColorScheme scheme, Product product, bool low) {
    final text = !product.trackStock
        ? 'To order'
        : '${formatQuantity(product.stock, isWeighed: product.isWeighed)}${product.isWeighed ? ' kg' : ''} left';
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: low
            ? StatusChip.readable(AppTokens.brandWarning, Theme.of(context).brightness)
            : scheme.onSurfaceVariant,
        fontSize: 12,
        fontWeight: low ? FontWeight.w600 : FontWeight.w400,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}
