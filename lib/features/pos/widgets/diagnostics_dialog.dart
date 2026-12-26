import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../app_providers.dart';
import '../../../data/db/app_database.dart';
import '../../../data/sync/sync_engine.dart';
import '../../../core/theme.dart';
import '../../../data/models/store_settings.dart';
import '../../../shared/app_ui.dart';
import '../../../shared/currency.dart';
import '../pos_data_controller.dart';

/// Shows the contents of the sync queue and lets the user force-drain it.
/// Useful when a sale appears "queued" forever to find out why.
class DiagnosticsDialog extends ConsumerWidget {
  const DiagnosticsDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(syncStatusProvider).asData?.value ?? const SyncStatus();
    final db = ref.watch(appDatabaseProvider);
    final settings = ref.watch(posDataProvider.select((s) => s.settings)) ?? StoreSettings();
    final scheme = Theme.of(context).colorScheme;

    return AlertDialog(
      title: const Text('Sync diagnostics'),
      content: SizedBox(
        width: 540,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _StatusBlock(status: status),
            const SizedBox(height: 12),
            // Sales the server hasn't confirmed. Held separately from the queue
            // list because this is money: the local sale ledger — not the queue
            // — is what guarantees nothing is lost, and the operator should be
            // able to see exactly which takings are still on the device.
            FutureBuilder<List<SaleRow>>(
              future: db.unsyncedSales(limit: 100),
              builder: (context, snap) {
                final unsynced = snap.data ?? const <SaleRow>[];
                if (unsynced.isEmpty) return const SizedBox.shrink();
                final value =
                    unsynced.fold<double>(0, (a, s) => a + s.total);
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  ),
                  child: Row(
                    children: [
                      Icon(Symbols.receipt_long_rounded,
                          size: 20, color: scheme.onErrorContainer),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${unsynced.length} sale${unsynced.length == 1 ? '' : 's'} '
                          '(${formatCurrency(value, settings)}) saved on this computer and not sent yet. '
                          'They are safe and will be sent again. Do not enter them twice.',
                          style: TextStyle(color: scheme.onErrorContainer),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SectionLabel('Waiting to be sent'),
            const SizedBox(height: 6),
            Expanded(
              child: FutureBuilder<List<SyncQueueRow>>(
                future: _allEntries(db),
                builder: (context, snap) {
                  if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                  final rows = snap.data!;
                  if (rows.isEmpty) {
                    return const EmptyState(icon: Symbols.cloud_done_rounded, title: 'Everything is synced');
                  }
                  return ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const SizedBox.shrink(),
                    itemBuilder: (_, i) => _QueueEntryTile(entry: rows[i]),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (status.deadLetter > 0)
          TextButton.icon(
            icon: const Icon(Symbols.refresh_rounded),
            label: Text('Retry failed (${status.deadLetter})'),
            onPressed: () => ref.read(syncEngineProvider).retryDeadLetters(),
          ),
        FilledButton.icon(
          icon: const Icon(Symbols.sync_rounded),
          label: const Text('Sync now'),
          onPressed: status.online ? () => ref.read(syncEngineProvider).drain() : null,
        ),
      ],
    );
  }

  /// Live (due) entries followed by parked (dead-lettered) ones, so the
  /// operator can see both what's waiting and what's stuck.
  Future<List<SyncQueueRow>> _allEntries(AppDatabase db) async {
    final live = await db.dueSyncEntries(
      now: DateTime.now().millisecondsSinceEpoch + const Duration(days: 30).inMilliseconds,
      limit: 100,
    );
    final parked = await db.deadLetterEntries(limit: 100);
    return [...live, ...parked];
  }
}

class _StatusBlock extends StatelessWidget {
  const _StatusBlock({required this.status});
  final SyncStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _kv('Internet', status.online ? 'Connected' : 'Not connected'),
          _kv('Waiting', status.pending.toString()),
          if (status.struggling > 0)
            _kv('Trying again', status.struggling.toString(),
                valueColor: scheme.error),
          if (status.deadLetter > 0)
            _kv('Refused', status.deadLetter.toString(), valueColor: scheme.error),
          if (status.lastSyncedAt != null)
            _kv('Last sync', _when(status.lastSyncedAt!.toLocal())),
          if (status.lastError != null) ...[
            const SizedBox(height: 6),
            Text(
              'Last error:',
              style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600, fontSize: 12),
            ),
            Text(status.lastError!, style: TextStyle(color: scheme.error, fontSize: 13)),
          ],
        ],
      ),
    );
  }

  Widget _kv(String k, String v, {Color? valueColor}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(
          children: [
            SizedBox(width: 110, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w500))),
            Expanded(
              child: Text(
                v,
                style: TextStyle(
                  color: valueColor,
                  fontWeight: valueColor != null ? FontWeight.w600 : null,
                ),
              ),
            ),
          ],
        ),
      );
}

class _QueueEntryTile extends StatelessWidget {
  const _QueueEntryTile({required this.entry});
  final SyncQueueRow entry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final nextAttempt = entry.nextAttemptAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(entry.nextAttemptAt).toLocal()
        : null;
    final parked = entry.deadLetter == 1;
    return ListTile(
      leading: Icon(
        parked
            ? Symbols.report_rounded
            : (entry.lastError == null ? Symbols.cloud_rounded : Symbols.error_rounded),
        color: parked
            ? scheme.error
            : (entry.lastError == null ? scheme.primary : scheme.tertiary),
      ),
      title: Row(
        children: [
          Expanded(child: Text(_what(entry.method, entry.endpoint), overflow: TextOverflow.ellipsis)),
          if (parked)
            StatusChip('Refused', color: scheme.error),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (entry.refKey != null) Text('${entry.method} ${entry.endpoint} · ${entry.refKey}', overflow: TextOverflow.ellipsis),
          if (entry.retries > 0) Text('Tried ${entry.retries} time${entry.retries == 1 ? '' : 's'}'),
          if (entry.lastError != null)
            Text(entry.lastError!, style: TextStyle(color: scheme.error, fontSize: 13)),
          if (!parked && nextAttempt != null)
            Text('Next try ${_when(nextAttempt)}'),
        ],
      ),
      dense: true,
    );
  }
}

String _when(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final now = DateTime.now();
  final clock = '${two(d.hour)}:${two(d.minute)}';
  if (d.year == now.year && d.month == now.month && d.day == now.day) return 'today $clock';
  return '${two(d.day)}/${two(d.month)}/${d.year} $clock';
}

/// The queued request in shop words. Anything unrecognised shows as it is:
/// support can still read it.
String _what(String method, String endpoint) {
  final path = endpoint.toLowerCase();
  if (path.contains('return')) return 'Return';
  if (path.contains('payment')) return 'Payment';
  if (path.contains('stock-take')) return 'Stock take';
  if (path.contains('stock')) return 'Stock change';
  if (path.contains('sale')) return 'Sale';
  if (path.contains('expense')) return 'Expense';
  if (path.contains('customer')) return 'Customer';
  if (path.contains('product')) return 'Product';
  return '$method $endpoint';
}
