import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/models/product.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/currency.dart';
import '../../../shared/app_ui.dart';

/// Search + pick a product. Returns the chosen [Product] (or `null` if the
/// user cancelled). Used by the page-level "Receive shipment" flow so the
/// cashier doesn't have to find the row first.
class ProductPickerDialog extends ConsumerStatefulWidget {
  const ProductPickerDialog({
    super.key,
    required this.settings,
    this.title = 'Pick a product',
    this.subtitle = 'Search by name, SKU or barcode',
  });

  final StoreSettings settings;
  final String title;
  final String subtitle;

  static Future<Product?> show(
    BuildContext context, {
    required StoreSettings settings,
    String title = 'Pick a product',
    String subtitle = 'Search by name, SKU or barcode',
  }) {
    return showDialog<Product?>(
      context: context,
      builder: (_) => ProductPickerDialog(
        settings: settings,
        title: title,
        subtitle: subtitle,
      ),
    );
  }

  @override
  ConsumerState<ProductPickerDialog> createState() =>
      _ProductPickerDialogState();
}

class _ProductPickerDialogState extends ConsumerState<ProductPickerDialog> {
  final _search = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final productsAsync =
        ref.watch(_productPickerListProvider);

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DialogHeader(title: widget.title, subtitle: widget.subtitle),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppTokens.s6, AppTokens.s1, AppTokens.s6, AppTokens.s3),
              child: AppSearchField(
                controller: _search,
                autofocus: true,
                hint: 'Name, SKU or barcode',
                onChanged: (v) => setState(() => _q = v),
              ),
            ),
            Flexible(
              child: productsAsync.when(
                data: (all) => _list(scheme, _filter(all)),
                loading: () =>
                    const Center(child: CircularProgressIndicator()),
                error: (e, _) =>
                    Center(child: Text('Error: $e')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Product> _filter(List<Product> all) {
    // Not archived items, and not dishes made to order: neither has a stock
    // count to add a delivery to.
    final active = all.where((p) => p.isActive && p.trackStock).toList();
    final q = _q.trim().toLowerCase();
    if (q.isEmpty) return active;
    return active
        .where((p) =>
            p.name.toLowerCase().contains(q) ||
            p.sku.toLowerCase().contains(q) ||
            (p.barcode ?? '').toLowerCase().contains(q) ||
            (p.brand ?? '').toLowerCase().contains(q))
        .toList();
  }

  Widget _list(ColorScheme scheme, List<Product> products) {
    if (products.isEmpty) {
      return const EmptyState(icon: Symbols.search_off_rounded, title: 'No products match');
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.s3, 0, AppTokens.s3, AppTokens.s4,
      ),
      itemCount: products.length,
      separatorBuilder: (_, _) => const SizedBox.shrink(),
      itemBuilder: (_, i) => _row(scheme, products[i]),
    );
  }

  Widget _row(ColorScheme scheme, Product p) => AppRow(
        leading: RowTile(
          icon: Symbols.inventory_2_rounded,
          imageUrl: p.imageUrls.isEmpty ? null : p.imageUrls.first,
        ),
        title: p.name,
        subtitle: Text(p.sku),
        value: '${_fmt(p.stock)}${p.isWeighed ? ' kg' : ''} left',
        below: Text(formatCurrency(p.price, widget.settings)),
        onTap: () => Navigator.of(context).pop(p),
      );

  static String _fmt(double v) {
    if (v == v.truncateToDouble()) return v.toStringAsFixed(0);
    return v.toStringAsFixed(1);
  }
}

/// Local stream — we want all products (active + archived) so this could be
/// reused for archive-restore flows later; we filter to active in the dialog.
final _productPickerListProvider = StreamProvider<List<Product>>((ref) {
  return ref.watch(productsRepositoryProvider).watchAll();
});
