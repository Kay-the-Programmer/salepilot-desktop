import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/db/app_database.dart';
import '../../../shared/app_ui.dart';

/// Recent stock-movement log. Local audit trail that survives queue drain —
/// so even after a movement has been pushed to the server, history stays
/// visible to the cashier without needing an API call.
class StockActivityDialog extends ConsumerWidget {
  const StockActivityDialog({super.key, this.productId, this.productName});

  /// When non-null, filter the log to a single product.
  final String? productId;
  final String? productName;

  static Future<void> show(
    BuildContext context, {
    String? productId,
    String? productName,
  }) {
    return showDialog(
      context: context,
      builder: (_) => StockActivityDialog(
        productId: productId,
        productName: productName,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final movements = productId == null
        ? ref.watch(stockMovementsProvider)
        : ref.watch(stockMovementsForProductProvider(productId!));

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DialogHeader(
              title: productId == null ? 'Stock activity' : 'Stock history',
              subtitle: productName ?? 'Every change made on this computer',
            ),
            // Body
            Flexible(
              child: movements.when(
                data: (list) => list.isEmpty
                    ? _empty(scheme)
                    : _list(scheme, list),
                loading: () =>
                    const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppTokens.s5),
                    child: Text('Error: $e'),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppTokens.s4),
          ],
        ),
      ),
    );
  }

  Widget _empty(ColorScheme scheme) => const EmptyState(
        icon: Symbols.history_rounded,
        title: 'No activity yet',
        message: 'Changes you make to stock will show here.',
      );

  Widget _list(ColorScheme scheme, List<StockMovementRow> list) {
    return ListView.separated(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTokens.s3,
        vertical: AppTokens.s2,
      ),
      itemCount: list.length,
      separatorBuilder: (_, _) => const SizedBox.shrink(),
      itemBuilder: (_, i) => _MovementRow(movement: list[i]),
    );
  }
}

/// Provider exposing recent stock movements from the local DB.
final stockMovementsProvider = StreamProvider<List<StockMovementRow>>((ref) {
  return ref.watch(productsRepositoryProvider).watchStockMovements(limit: 100);
});

/// Stream movements filtered to a single product. Use `.family` so each
/// product gets its own cached stream.
final stockMovementsForProductProvider =
    StreamProvider.family<List<StockMovementRow>, String>((ref, productId) {
  return ref
      .watch(productsRepositoryProvider)
      .watchStockMovements(limit: 100, productId: productId);
});

class _MovementRow extends StatelessWidget {
  const _MovementRow({required this.movement});
  final StockMovementRow movement;

  @override
  Widget build(BuildContext context) {
    final positive = movement.delta > 0;
    final color = positive ? AppTokens.brandSuccess : AppTokens.brandWarning;
    return AppRow(
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: color.withValues(alpha: 0.15),
        child: Icon(
          positive ? Symbols.arrow_upward_rounded : Symbols.arrow_downward_rounded,
          size: 20,
          color: StatusChip.readable(color, Theme.of(context).brightness),
        ),
      ),
      title: movement.productName,
      subtitle: Text('${movement.reason} · ${_formatTime(movement.createdAt)}'),
      value: '${positive ? '+' : ''}${_fmt(movement.delta)}',
      below: Text('${_fmt(movement.previousStock)} to ${_fmt(movement.newStock)}'),
      trailing: movement.synced == 0
          ? const Tooltip(
              message: 'Saved here. Not on the server yet.',
              child: Icon(Symbols.cloud_upload_rounded, size: 20),
            )
          : null,
    );
  }

  static String _fmt(double v) {
    if (v == v.truncateToDouble()) return v.toStringAsFixed(0);
    return v.toStringAsFixed(1);
  }

  static String _formatTime(int millis) {
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inSeconds < 60) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    // Older: show absolute date
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }
}
