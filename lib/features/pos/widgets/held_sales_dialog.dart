import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../app_providers.dart';
import '../cart_controller.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/app_ui.dart';
import '../../../shared/currency.dart';
import '../../../shared/tap_guard.dart';
import '../pos_data_controller.dart';

class HeldSalesDialog extends ConsumerWidget {
  const HeldSalesDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(appDatabaseProvider);
    final settings = ref.watch(posDataProvider.select((s) => s.settings)) ?? StoreSettings();
    return AlertDialog(
      title: const Text('Held sales'),
      content: SizedBox(
        width: 460,
        height: 380,
        child: StreamBuilder(
          stream: db.watchHeldSales(),
          builder: (context, snap) {
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final list = snap.data!;
            if (list.isEmpty) {
              return const EmptyState(
                icon: Symbols.pause_circle_rounded,
                title: 'No held sales',
                message: 'Tap Hold at the till to put a sale aside and serve the next customer.',
              );
            }
            return ListView.separated(
              itemCount: list.length,
              separatorBuilder: (_, _) => const SizedBox.shrink(),
              itemBuilder: (_, i) {
                final h = list[i];
                final held = HeldCart.decode(h.cartJson);
                final items = held.cart.items;
                final who = held.cart.customer?.name ?? held.cart.customerPhone;
                final count = items.length;
                final total = items.fold<double>(0, (s, it) => s + it.lineTotal);
                final createdAt = DateTime.fromMillisecondsSinceEpoch(h.createdAt).toLocal();
                Future<void> recall() async {
                  final cart = ref.read(cartProvider);
                  if (cart.items.isNotEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Clear or hold the current sale first')),
                    );
                    return;
                  }
                  ref.read(cartProvider.notifier).resumeHeld(held);
                  await db.removeHeldSale(h.id);
                  if (context.mounted) Navigator.pop(context);
                }

                // What is in it says which sale it is; a count does not.
                return AppRow(
                  title: items.map((it) => it.name).join(', '),
                  subtitle: Text(
                    '${who == null ? '' : '$who · '}'
                    '$count item${count == 1 ? '' : 's'} · ${_relativeTime(createdAt)}'
                    '${h.note == null ? '' : ' · ${h.note}'}',
                  ),
                  value: formatCurrency(total, settings),
                  onTap: recall,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FilledButton.tonal(onPressed: recall, child: const Text('Resume')),
                      IconButton(
                        icon: const Icon(Symbols.delete_rounded),
                        tooltip: 'Discard',
                        onPressed: () async {
                          final sure = await showDialog<bool>(
                            context: context,
                            builder: (d) => AlertDialog(
                              title: const Text('Discard this sale?'),
                              content: Text('$count item${count == 1 ? '' : 's'} held ${_relativeTime(createdAt)}. '
                                  'You cannot get it back.'),
                              actions: [
                                TextButton(onPressed: () => popOnce(d, false), child: const Text('Keep it')),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Theme.of(d).colorScheme.error,
                                    foregroundColor: Theme.of(d).colorScheme.onError,
                                  ),
                                  onPressed: () => popOnce(d, true),
                                  child: const Text('Discard'),
                                ),
                              ],
                            ),
                          );
                          if (sure == true) await db.removeHeldSale(h.id);
                        },
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }

  String _relativeTime(DateTime t) {
    final diff = DateTime.now().difference(t);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}
