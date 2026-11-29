import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app_providers.dart';
import '../../../data/db/app_database.dart';
import '../../../data/sync/sync_engine.dart';

/// Shows the contents of the sync queue and lets the user force-drain it.
/// Useful when a sale appears "queued" forever to find out why.
class DiagnosticsDialog extends ConsumerWidget {
  const DiagnosticsDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(syncStatusProvider).asData?.value ?? const SyncStatus();
    final db = ref.watch(appDatabaseProvider);
    final scheme = Theme.of(context).colorScheme;

    return AlertDialog(
      title: const Text('Sync diagnostics'),
      content: SizedBox(
        width: 540,
        height: 480,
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
                    color: scheme.error.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.receipt_long_outlined,
                          size: 18, color: scheme.error),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${unsynced.length} sale${unsynced.length == 1 ? '' : 's'} '
                          '(${value.toStringAsFixed(2)}) saved on this device, '
                          'not yet on the server. They are kept and retried — '
                          'do not re-enter them.',
                          style: TextStyle(fontSize: 12, color: scheme.error),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const Text('Queued operations', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Expanded(
              child: FutureBuilder<List<SyncQueueRow>>(
                future: _allEntries(db),
                builder: (context, snap) {
                  if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                  final rows = snap.data!;
                  if (rows.isEmpty) {
                    return const Center(child: Text('Queue is empty'));
                  }
                  return ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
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
            icon: const Icon(Icons.refresh, size: 18),
            label: Text('Retry failed (${status.deadLetter})'),
            onPressed: () => ref.read(syncEngineProvider).retryDeadLetters(),
          ),
        FilledButton.icon(
          icon: const Icon(Icons.sync),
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
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _kv('Network', status.online ? 'Online' : 'Offline'),
          _kv('Phase', status.phase.name),
          _kv('Pending', status.pending.toString()),
          if (status.struggling > 0)
            _kv('Retrying (stuck)', status.struggling.toString(),
                valueColor: scheme.error),
          if (status.deadLetter > 0)
            _kv('Failed (parked)', status.deadLetter.toString(), valueColor: scheme.error),
          if (status.lastSyncedAt != null)
            _kv('Last sync', status.lastSyncedAt!.toLocal().toString()),
          if (status.lastError != null) ...[
            const SizedBox(height: 6),
            Text(
              'Last error:',
              style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600, fontSize: 12),
            ),
            Text(status.lastError!, style: TextStyle(color: scheme.error, fontSize: 12)),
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
                  fontWeight: valueColor != null ? FontWeight.w700 : null,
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
            ? Icons.report_gmailerrorred
            : (entry.lastError == null ? Icons.cloud_queue : Icons.error_outline),
        color: parked
            ? scheme.error
            : (entry.lastError == null ? scheme.primary : scheme.tertiary),
      ),
      title: Row(
        children: [
          Expanded(child: Text('${entry.method} ${entry.endpoint}')),
          if (parked)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: scheme.error.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text('PARKED',
                  style: TextStyle(color: scheme.error, fontSize: 10, fontWeight: FontWeight.w800)),
            ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (entry.refKey != null) Text('ref: ${entry.refKey}'),
          if (entry.retries > 0) Text('retries: ${entry.retries}'),
          if (entry.lastError != null)
            Text(entry.lastError!, style: TextStyle(color: scheme.error, fontSize: 12)),
          if (!parked && nextAttempt != null)
            Text('next attempt: $nextAttempt', style: const TextStyle(fontSize: 11)),
        ],
      ),
      dense: true,
    );
  }
}
