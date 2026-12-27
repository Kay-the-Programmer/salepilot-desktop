import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

import '../../core/logger.dart';
import '../db/app_database.dart';
import '../repositories/sales_repository.dart';

enum SyncPhase { idle, syncing, error }

class SyncStatus {
  const SyncStatus({
    this.phase = SyncPhase.idle,
    this.pending = 0,
    this.deadLetter = 0,
    this.struggling = 0,
    this.online = true,
    this.lastError,
    this.lastSyncedAt,
  });

  final SyncPhase phase;
  final int pending;

  /// Entries parked after permanent failure / exhausted retries. Need review.
  final int deadLetter;

  /// Live entries that keep failing. Still retrying (a sale is never parked),
  /// but the operator should know something isn't getting through.
  final int struggling;
  final bool online;
  final String? lastError;
  final DateTime? lastSyncedAt;

  /// Anything the operator should act on: parked entries or ones stuck retrying.
  int get needsAttention => deadLetter + struggling;

  SyncStatus copyWith({
    SyncPhase? phase,
    int? pending,
    int? deadLetter,
    int? struggling,
    bool? online,
    String? lastError,
    DateTime? lastSyncedAt,
    bool clearError = false,
  }) {
    return SyncStatus(
      phase: phase ?? this.phase,
      pending: pending ?? this.pending,
      deadLetter: deadLetter ?? this.deadLetter,
      struggling: struggling ?? this.struggling,
      online: online ?? this.online,
      lastError: clearError ? null : (lastError ?? this.lastError),
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    );
  }
}

class SyncEngine {
  SyncEngine({
    required this.db,
    required this.sales,
    bool recoverOnStart = true,
  }) {
    _statusCtrl.add(const SyncStatus());
    _watchConnectivity();
    _watchPendingCount();
    if (recoverOnStart) recoverAndDrain();
    _tickTimer = Timer.periodic(const Duration(seconds: 30), (_) => drain());
  }

  /// First thing on launch: make sure every sale the device recorded is
  /// represented in the queue (see [SalesRepository.recoverUnsyncedSales]),
  /// then push. A crash, a force-quit or a bad park in an earlier session can
  /// leave a paid-for sale with no queue entry; this is what brings it back.
  Future<void> recoverAndDrain() async {
    final recovered = await sales.recoverUnsyncedSales();
    if (recovered > 0) {
      log.i('Sync recovery: re-queued $recovered unsynced sale(s)');
    }
    await drain();
  }

  final AppDatabase db;
  final SalesRepository sales;

  final _statusCtrl = StreamController<SyncStatus>.broadcast();
  SyncStatus _status = const SyncStatus();
  Stream<SyncStatus> get status => _statusCtrl.stream;
  SyncStatus get current => _status;

  StreamSubscription? _connSub;
  Timer? _tickTimer;
  Timer? _pendingCountTimer;
  bool _draining = false;
  // Set the moment a store switch tears this engine down. A poll or a drain
  // already in flight must not touch the closing database or the closed status
  // stream on its way out.
  bool _disposed = false;

  void _emit(SyncStatus next) {
    if (_disposed) return;
    _status = next;
    _statusCtrl.add(next);
  }

  Future<void> _watchPendingCount() async {
    // Poll pending count cheaply every 5s — Drift doesn't expose a stream for
    // arbitrary aggregates without extra setup, and 5s granularity is fine.
    _pendingCountTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      final count = await db.pendingSyncCount();
      final dead = await db.deadLetterCount();
      final stuck = await db.strugglingEntryCount();
      if (count != _status.pending ||
          dead != _status.deadLetter ||
          stuck != _status.struggling) {
        _emit(
          _status.copyWith(pending: count, deadLetter: dead, struggling: stuck),
        );
      }
    });
    final initial = await db.pendingSyncCount();
    final dead = await db.deadLetterCount();
    final stuck = await db.strugglingEntryCount();
    _emit(
      _status.copyWith(pending: initial, deadLetter: dead, struggling: stuck),
    );
  }

  /// Re-arm any dead-lettered entries and try to flush them now. Surfaced as a
  /// manual "retry failed" action in the diagnostics screen.
  Future<void> retryDeadLetters() async {
    await db.retryDeadLetters();
    // Also rebuild anything missing from the queue — the operator hitting
    // "retry" wants everything on the device pushed, not just parked rows.
    await recoverAndDrain();
  }

  void _watchConnectivity() {
    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      final online = results.any((r) => r != ConnectivityResult.none);
      _emit(_status.copyWith(online: online));
      if (online) {
        // Fire and forget — when connectivity returns, drain immediately.
        drain();
      }
    });
  }

  Future<void> drain() async {
    if (_disposed || _draining) return;
    if (!_status.online) {
      // Don't trust a stale "offline": on Windows the connectivity stream can
      // miss the adapter coming back, and the flag would then block every sync
      // forever. Re-check before giving up.
      if (!await _recheckConnectivity()) return;
    }
    _draining = true;
    _emit(_status.copyWith(phase: SyncPhase.syncing, clearError: true));
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final entries = await db.dueSyncEntries(now: now);
      if (entries.isEmpty) {
        _emit(
          _status.copyWith(
            phase: SyncPhase.idle,
            pending: await db.pendingSyncCount(),
            deadLetter: await db.deadLetterCount(),
            struggling: await db.strugglingEntryCount(),
            lastSyncedAt: DateTime.now(),
          ),
        );
        return;
      }
      var stalled = false;
      // Entries that failed this pass, keyed by the resource they address. Order
      // matters *per resource* (two edits to the same product must land in
      // order), but not across resources — so a stuck entry only holds back its
      // own resource instead of wedging the whole queue behind it. An entry that
      // is access-blocked (403 permission, 402 paywall) never dead-letters, so
      // breaking here used to strand every later stock adjustment indefinitely.
      final stalledKeys = <String>{};
      for (final queued in entries) {
        // Re-read: an earlier entry in this batch may have rewritten this one's
        // endpoint (a queued product create landing swaps its `local-*` id for
        // the server id), and the in-memory copy would still hold the old path.
        final e = await db.syncEntryById(queued.id);
        if (e == null || e.deadLetter == 1) continue;
        final key = _resourceKey(e);
        if (stalledKeys.contains(key)) continue;
        // A mutation addressing a `local-*` product can't be pushed until that
        // product's create lands and the id is remapped — hold it, don't burn
        // its retries on a guaranteed 404.
        if (await _awaitingCreate(e)) {
          stalled = true;
          continue;
        }
        final result = await sales.pushQueueEntry(e);
        // `done` / `deadLettered` leave the active queue, so we keep going.
        if (result == PushResult.retryLater) {
          stalled = true;
          stalledKeys.add(key);
        }
      }
      _emit(
        _status.copyWith(
          phase: stalled ? SyncPhase.error : SyncPhase.idle,
          pending: await db.pendingSyncCount(),
          deadLetter: await db.deadLetterCount(),
          struggling: await db.strugglingEntryCount(),
          lastSyncedAt: DateTime.now(),
        ),
      );
    } catch (e, st) {
      log.e('Sync drain failed', error: e, stackTrace: st);
      _emit(_status.copyWith(phase: SyncPhase.error, lastError: e.toString()));
    } finally {
      _draining = false;
    }
  }

  /// Polls the platform directly for the current connectivity, updating the
  /// cached flag. Returns true when we're clear to attempt a push.
  Future<bool> _recheckConnectivity() async {
    try {
      final results = await Connectivity().checkConnectivity();
      final online = results.any((r) => r != ConnectivityResult.none);
      if (online != _status.online) _emit(_status.copyWith(online: online));
      return online;
    } catch (_) {
      // No answer from the platform — assume reachable and let HTTP decide.
      return true;
    }
  }

  /// The entity an entry mutates — `/products/<id>/stock` and
  /// `/products/<id>` share a key; unrelated endpoints don't. Entries carrying a
  /// ref key (each sale, each return) are their own resource, so one sale the
  /// server keeps rejecting can't hold up the sales queued after it.
  static String _resourceKey(SyncQueueRow e) {
    if (e.refKey != null) return 'ref:${e.refKey}';
    final parts = e.endpoint.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.length >= 2) return '/${parts[0]}/${parts[1]}';
    return e.endpoint;
  }

  /// True when the entry addresses, or sells, a product whose create is still
  /// queued.
  Future<bool> _awaitingCreate(SyncQueueRow e) async {
    final ids = {
      for (final m in RegExp(r'local-[0-9a-f-]{36}').allMatches('${e.endpoint} ${e.bodyJson}'))
        m[0]!,
    };
    for (final id in ids) {
      // No live create left (it synced or was parked) — let it run and fail
      // visibly rather than hold it forever.
      final create = await db.liveEntryForRefKey('product:$id');
      if (create != null && create.id != e.id) return true;
    }
    return false;
  }

  Future<void> dispose() async {
    _disposed = true;
    _tickTimer?.cancel();
    // Left running, this kept polling a database the store switch had already
    // closed, and emitting onto a closed controller.
    _pendingCountTimer?.cancel();
    await _connSub?.cancel();
    await _statusCtrl.close();
  }
}
