import 'package:flutter/material.dart';

import '../../../data/models/product.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';

/// Shown when the cashier tries to add a product whose stock is exhausted
/// (or already fully in the cart).
class OutOfStockDialog extends StatelessWidget {
  const OutOfStockDialog({super.key, required this.product, required this.settings});
  final Product product;
  final StoreSettings settings;

  static Future<void> show(BuildContext context, Product product, StoreSettings settings) {
    return showDialog<void>(
      context: context,
      builder: (_) => OutOfStockDialog(product: product, settings: settings),
    );
  }

  @override
  Widget build(BuildContext context) {
    final left = product.stock;
    return AlertDialog(
      title: Text(left > 0 ? 'Only ${formatQuantity(left, isWeighed: product.isWeighed)} left' : 'Out of stock'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Text(
          left > 0
              ? 'All the ${product.name} you have is already in this sale. If there is more on the shelf, '
                  'correct the count under Stock.'
              : '${product.name} shows none left. If there is some on the shelf, correct the count or '
                  'receive a delivery under Stock.',
        ),
      ),
      actions: [
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
      ],
    );
  }
}

/// Shown once when an item is added and the resulting stock drops at or below
/// the product's `reorderPoint`. Non-blocking; cashier dismisses.
class LowStockAlertDialog extends StatelessWidget {
  const LowStockAlertDialog({super.key, required this.product, required this.remaining});
  final Product product;
  final double remaining;

  static Future<void> show(BuildContext context, Product product, double remaining) {
    return showDialog<void>(
      context: context,
      builder: (_) => LowStockAlertDialog(product: product, remaining: remaining),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Running low'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Text(
          '${product.name}: ${formatQuantity(remaining, isWeighed: product.isWeighed)} left after this sale. '
          'Time to order more.',
        ),
      ),
      actions: [
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
      ],
    );
  }
}
