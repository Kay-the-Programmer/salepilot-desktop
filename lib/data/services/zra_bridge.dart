/// The till's end of ZRA Smart Invoice.
///
/// Why this exists on the till at all, rather than on our server where every
/// other integration lives: the VSDC is not a cloud API. It is a Java
/// application ZRA has the taxpayer install on their OWN counter PC, holding
/// its own API keys, answering on `http://localhost:8080/zravsdc`. A machine
/// in a datacentre cannot reach it. So the server is a WORK QUEUE and this is
/// the only thing in the system that can actually file an invoice.
///
/// The loop, once every [interval]:
///
///   1. ask the server for work      — GET  /api/zra/work
///   2. post each filing to the VSDC — POST http://localhost:8080/zravsdc/...
///   3. tell the server what it said — POST /api/zra/work
///
/// Nothing about the shop's ZRA setup is stored here. The address, the TPIN,
/// the branch and the device id all arrive with the work, so moving a shop to
/// a new VSDC takes effect on every till's next poll with nothing to reinstall.
library;

import 'dart:async';

import '../../core/app_prefs.dart';
import '../../core/logger.dart';
import '../api/api_client.dart';
import 'vsdc_client.dart';

/* ─────────────────────────── what the server hands out ─────────────────────── */

class ZraFollowUp {
  const ZraFollowUp({required this.path, required this.body});

  factory ZraFollowUp.fromJson(Map<String, dynamic> json) => ZraFollowUp(
        path: '${json['path'] ?? ''}',
        body: _mapOf(json['body']) ?? const {},
      );

  final String path;
  final Map<String, dynamic> body;
}

class ZraFiling {
  const ZraFiling({
    required this.id,
    required this.saleId,
    required this.kind,
    required this.payload,
    required this.followUps,
    required this.attempts,
  });

  factory ZraFiling.fromJson(Map<String, dynamic> json) => ZraFiling(
        id: '${json['id'] ?? ''}',
        saleId: '${json['saleId'] ?? ''}',
        kind: '${json['kind'] ?? 'sale'}',
        payload: _mapOf(json['payload']) ?? const {},
        followUps: (json['followUps'] as List?)
                ?.map((f) => ZraFollowUp.fromJson(_mapOf(f) ?? const {}))
                .where((f) => f.path.isNotEmpty)
                .toList() ??
            const [],
        attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String saleId;

  /// `sale` or `refund`. A refund files as a credit note against the original.
  final String kind;
  final Map<String, dynamic> payload;

  /// The stock calls the spec names as dependencies of this invoice. Posted
  /// after it, never before: a stock movement for an invoice ZRA refused would
  /// declare goods leaving against a sale that does not exist.
  final List<ZraFollowUp> followUps;

  /// How many times this filing has been handed to a till. More than one means
  /// a previous holder may have posted it and died before reporting back — see
  /// the lookup in [ZraBridge._fileOne].
  final int attempts;
}

/// The standing backlog, as the server sees it.
class ZraQueue {
  const ZraQueue({
    this.pending = 0,
    this.claimed = 0,
    this.filed = 0,
    this.rejected = 0,
  });

  factory ZraQueue.fromJson(Map<String, dynamic> json) => ZraQueue(
        pending: (json['pending'] as num?)?.toInt() ?? 0,
        claimed: (json['claimed'] as num?)?.toInt() ?? 0,
        filed: (json['filed'] as num?)?.toInt() ?? 0,
        rejected: (json['rejected'] as num?)?.toInt() ?? 0,
      );

  final int pending;
  final int claimed;
  final int filed;

  /// Filings ZRA refused. These will not be retried on their own — the cause
  /// is in the data and a person has to fix it.
  final int rejected;

  int get waiting => pending + claimed;
}

class ZraWork {
  const ZraWork({
    required this.vsdcUrl,
    required this.salesPath,
    required this.lookupPath,
    required this.tpin,
    required this.bhfId,
    required this.invcSdcId,
    required this.queue,
    required this.filings,
  });

  factory ZraWork.fromJson(Map<String, dynamic> json) => ZraWork(
        vsdcUrl: _trimmed(json['vsdcUrl']),
        salesPath: '${json['salesPath'] ?? ''}',
        lookupPath: '${json['lookupPath'] ?? ''}',
        tpin: '${json['tpin'] ?? ''}',
        bhfId: '${json['bhfId'] ?? ''}',
        invcSdcId: _trimmed(json['invcSdcId']),
        queue: ZraQueue.fromJson(_mapOf(json['queue']) ?? const {}),
        filings: (json['filings'] as List?)
                ?.map((f) => ZraFiling.fromJson(_mapOf(f) ?? const {}))
                .where((f) => f.id.isNotEmpty)
                .toList() ??
            const [],
      );

  /// Null when the shop has not switched ZRA on, or has not connected a device.
  final String? vsdcUrl;
  final String salesPath;
  final String lookupPath;
  final String tpin;
  final String bhfId;

  /// The device's SDC id, needed by the duplicate lookup. Null until the
  /// device has been initialised by a build that stores it, or one filing has
  /// succeeded — and while it is null the lookup cannot be made.
  final String? invcSdcId;
  final ZraQueue queue;
  final List<ZraFiling> filings;

  bool get live => (vsdcUrl ?? '').isNotEmpty;
}

/* ───────────────────────────────── status ──────────────────────────────────── */

enum ZraPhase {
  /// The shop has not switched ZRA on. Nothing to show.
  off,

  /// ZRA is on for the shop, but the VSDC is not on THIS computer, so this
  /// till leaves the filing to the one that has it.
  standby,

  /// Everything filed.
  clear,

  /// Posting to the VSDC right now.
  filing,

  /// This is the fiscal computer and the VSDC is not answering. Sales are
  /// still being taken and are queued; nothing is lost, but nothing is filed.
  unreachable,

  /// ZRA refused something. It will not be retried on its own.
  attention,
}

class ZraStatus {
  const ZraStatus({
    this.phase = ZraPhase.off,
    this.waiting = 0,
    this.rejected = 0,
    this.filedHere = 0,
    this.lastError,
    this.lastFiledAt,
    this.isFiscalDevice = false,
  });

  final ZraPhase phase;

  /// Filings the server is still waiting to have posted.
  final int waiting;

  /// Filings ZRA refused, across the whole shop, not just this session.
  final int rejected;

  /// How many this till has got through since it started. For the diagnostics
  /// panel — evidence the loop is actually running.
  final int filedHere;
  final String? lastError;
  final DateTime? lastFiledAt;

  /// Whether this computer is the one that posts to the VSDC.
  final bool isFiscalDevice;

  bool get needsAttention =>
      phase == ZraPhase.attention || phase == ZraPhase.unreachable;

  ZraStatus copyWith({
    ZraPhase? phase,
    int? waiting,
    int? rejected,
    int? filedHere,
    String? lastError,
    DateTime? lastFiledAt,
    bool? isFiscalDevice,
    bool clearError = false,
  }) =>
      ZraStatus(
        phase: phase ?? this.phase,
        waiting: waiting ?? this.waiting,
        rejected: rejected ?? this.rejected,
        filedHere: filedHere ?? this.filedHere,
        lastError: clearError ? null : (lastError ?? this.lastError),
        lastFiledAt: lastFiledAt ?? this.lastFiledAt,
        isFiscalDevice: isFiscalDevice ?? this.isFiscalDevice,
      );
}

/* ──────────────────────────────── the poller ───────────────────────────────── */

class ZraBridge {
  ZraBridge({
    required this.api,
    required this.prefs,
    required this.storeId,
    VsdcClient? vsdc,
    this.interval = const Duration(seconds: 30),
    this.probeInterval = const Duration(minutes: 5),
    bool autoStart = true,
  }) : vsdc = vsdc ?? VsdcClient() {
    _status = ZraStatus(isFiscalDevice: prefs.isZraFiscalDevice(storeId) == true);
    if (autoStart) start();
  }

  final ApiClient api;
  final AppPrefs prefs;

  /// The signed-in shop. The fiscal-device answer is per shop as well as per
  /// machine: one computer can be the VSDC machine for the shop it sits in and
  /// have no business filing for another the same account can reach.
  final String? storeId;
  final VsdcClient vsdc;

  /// How often to poll while this machine is the fiscal device.
  final Duration interval;

  /// How often to ask "is the VSDC here?" while that is still unknown. Slower
  /// on purpose: a till that is not the fiscal machine should be close to free.
  final Duration probeInterval;

  final _ctrl = StreamController<ZraStatus>.broadcast();
  ZraStatus _status = const ZraStatus();
  Stream<ZraStatus> get status => _ctrl.stream;
  ZraStatus get current => _status;

  Timer? _timer;
  bool _running = false;
  bool _disposed = false;

  /// Consecutive ticks where the VSDC did not answer. Widens the gap between
  /// attempts so a wrong address is not knocked on every thirty seconds for
  /// the length of a trading day.
  int _unreachableRuns = 0;

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _maybeTick());
    // Don't make the shop wait a full interval for the first filing.
    Future<void>.delayed(const Duration(seconds: 2), _maybeTick);
  }

  DateTime? _lastTick;

  void _maybeTick() {
    final due = _dueGap();
    final last = _lastTick;
    if (last != null && DateTime.now().difference(last) < due) return;
    tick();
  }

  Duration _dueGap() {
    if (prefs.isZraFiscalDevice(storeId) != true) return probeInterval;
    if (_unreachableRuns >= 3) {
      // 2, 4, 8 minutes, capped. Still frequent enough that a VSDC coming back
      // after lunch is noticed within minutes.
      final minutes = 2 << ((_unreachableRuns - 3).clamp(0, 2));
      return Duration(minutes: minutes);
    }
    return interval;
  }

  /// One pass of the loop. Public so the status pill can offer "try now" and
  /// so the tests can drive it without waiting on a timer.
  Future<void> tick() async {
    if (_disposed || _running) return;
    if (storeId == null) return;
    _running = true;
    _lastTick = DateTime.now();
    try {
      final flagged = prefs.isZraFiscalDevice(storeId);
      if (flagged == false) {
        // Somebody turned this off for this machine deliberately.
        _emit(_status.copyWith(phase: ZraPhase.standby, isFiscalDevice: false));
        return;
      }
      if (flagged == null) {
        await _findOutIfFiscal();
        if (prefs.isZraFiscalDevice(storeId) != true) return;
      }
      await _drain();
    } catch (e, st) {
      log.e('ZRA tick failed', error: e, stackTrace: st);
      _emit(_status.copyWith(lastError: '$e'));
    } finally {
      _running = false;
    }
  }

  /// Whether the VSDC lives on this computer.
  ///
  /// Asked, not configured. A shop can have three tills and one VSDC, and only
  /// the machine that can reach it may claim work — claiming a filing it cannot
  /// post takes that filing out of the right till's reach for five minutes. So
  /// an unflagged till asks the server where the VSDC is WITHOUT claiming
  /// anything (`?limit=0`), knocks on the address, and only then starts work.
  ///
  /// This also covers the owner who set ZRA up in the web app rather than here:
  /// nothing on this machine was told anything, and it works it out anyway.
  Future<void> _findOutIfFiscal() async {
    final work = await _ask(probe: true);
    if (work == null) return;
    if (!work.live) {
      _emit(_status.copyWith(phase: ZraPhase.off, waiting: 0, rejected: 0));
      return;
    }
    final here = await vsdc.reachable(work.vsdcUrl!);
    await prefs.setZraFiscalDevice(storeId, here);
    if (here) {
      log.i('ZRA: the VSDC answers on this computer — this till will file.');
      _emit(_status.copyWith(isFiscalDevice: true, clearError: true));
    } else {
      _emit(_status.copyWith(
        phase: ZraPhase.standby,
        isFiscalDevice: false,
        waiting: work.queue.waiting,
        rejected: work.queue.rejected,
      ));
    }
  }

  /// Let the operator correct the guess from the settings screen. Answering
  /// "no" is as important as answering "yes": the back-office PC that happens
  /// to have Java on port 8080 should be able to say so.
  Future<void> setFiscalDevice(bool? value) async {
    await prefs.setZraFiscalDevice(storeId, value);
    _emit(_status.copyWith(isFiscalDevice: value == true, clearError: true));
    _unreachableRuns = 0;
    _lastTick = null;
    await tick();
  }

  Future<void> _drain() async {
    final work = await _ask();
    if (work == null) return;
    if (!work.live) {
      _emit(_status.copyWith(phase: ZraPhase.off, waiting: 0, rejected: 0));
      return;
    }

    var waiting = work.queue.waiting;
    var rejected = work.queue.rejected;
    if (work.filings.isEmpty) {
      _unreachableRuns = 0;
      _emit(_status.copyWith(
        phase: rejected > 0 ? ZraPhase.attention : ZraPhase.clear,
        waiting: waiting,
        rejected: rejected,
        isFiscalDevice: true,
        clearError: rejected == 0,
      ));
      return;
    }

    _emit(_status.copyWith(
      phase: ZraPhase.filing,
      waiting: waiting,
      rejected: rejected,
      isFiscalDevice: true,
    ));

    var filed = _status.filedHere;
    String? transportError;
    for (final filing in work.filings) {
      if (_disposed) return;
      if (transportError != null) {
        // The VSDC has stopped answering. The rest of this armful will fail the
        // same way, so they are handed straight back instead of being posted:
        // reporting each one clears its claim and sets its backoff, where
        // staying quiet would leave them locked to this till for five minutes.
        await _report(filing.id, transportError: transportError);
        continue;
      }
      final outcome = await _fileOne(work, filing);
      switch (outcome) {
        case _Unreachable(:final reason):
          transportError = reason;
          await _report(filing.id, transportError: reason);
        case _Filed(:final data, :final followUpError, :final recovered):
          await _report(
            filing.id,
            resultCd: '000',
            data: data,
            followUpError: followUpError,
          );
          filed += 1;
          waiting = (waiting - 1).clamp(0, 1 << 30);
          if (recovered) {
            log.w('ZRA: filing ${filing.id} was already at ZRA — recovered by '
                'lookup instead of being filed twice.');
          }
        case _Refused(:final resultCd, :final resultMsg):
          await _report(filing.id, resultCd: resultCd, resultMsg: resultMsg);
          rejected += 1;
          waiting = (waiting - 1).clamp(0, 1 << 30);
      }
    }

    if (transportError != null) {
      _unreachableRuns += 1;
      _emit(_status.copyWith(
        phase: ZraPhase.unreachable,
        waiting: waiting,
        rejected: rejected,
        filedHere: filed,
        lastError: transportError,
        isFiscalDevice: true,
      ));
      return;
    }
    _unreachableRuns = 0;
    _emit(_status.copyWith(
      phase: rejected > 0 ? ZraPhase.attention : ZraPhase.clear,
      waiting: waiting,
      rejected: rejected,
      filedHere: filed,
      lastFiledAt: filed > _status.filedHere ? DateTime.now() : null,
      isFiscalDevice: true,
      clearError: rejected == 0,
    ));
  }

  /// Post one filing, with the duplicate check in front of it.
  Future<_Outcome> _fileOne(ZraWork work, ZraFiling filing) async {
    final base = work.vsdcUrl!;

    // This filing has been handed out before, so the till that had it may have
    // posted it and lost power before it could report back. Ask ZRA what it
    // already holds before posting it again. Two filings of one sale overstate
    // the shop's turnover to the revenue authority, which is a worse thing to
    // fix than one filed late.
    if (filing.attempts > 1) {
      final recovered = await _lookUp(work, filing);
      if (recovered != null) {
        // The follow-up stock calls are NOT re-posted here. The previous holder
        // may have got through them, and a stock movement declared twice is a
        // false declaration; a stock record that may be missing is a
        // discrepancy the shop can see and correct. So the gap is reported
        // rather than papered over.
        return _Filed(
          data: recovered,
          recovered: true,
          followUpError: filing.followUps.isEmpty
              ? null
              : 'This invoice was already at ZRA and was recovered rather than '
                  'filed again, so its stock records were not re-sent. Check '
                  'the stock movements for this sale on the ZRA portal.',
        );
      }
    }

    final sent = await vsdc.post('$base${work.salesPath}', filing.payload);
    if (sent.unreachable) return _Unreachable(sent.transportError!);
    if (!sent.ok) {
      return _Refused(resultCd: sent.resultCd, resultMsg: sent.resultMsg);
    }

    // The invoice is through. Everything after this point is reported as a
    // follow-up problem, never as a failure of the invoice: the receipt is
    // printed and compliant, and saying otherwise would be the worse lie.
    String? followUpError;
    for (final followUp in filing.followUps) {
      final answer = await vsdc.post('$base${followUp.path}', followUp.body);
      if (answer.unreachable) {
        followUpError = '${followUp.path}: ${answer.transportError}';
        break;
      }
      if (!answer.ok) {
        followUpError =
            '${followUp.path}: ${answer.resultCd} ${answer.resultMsg}'.trim();
        break;
      }
    }
    return _Filed(data: sent.data ?? const {}, followUpError: followUpError);
  }

  /// Ask ZRA whether it already holds this invoice. Null when it does not, or
  /// when the question cannot be asked.
  Future<Map<String, dynamic>?> _lookUp(ZraWork work, ZraFiling filing) async {
    final sdcId = work.invcSdcId ?? '';
    final cisInvcNo = '${filing.payload['cisInvcNo'] ?? ''}';
    if (sdcId.isEmpty || cisInvcNo.isEmpty || work.lookupPath.isEmpty) {
      // The lookup needs all four fields and there is no honest way to guess
      // one. Said out loud rather than silently skipped, because the
      // alternative being taken is a second filing.
      log.w('ZRA: cannot check whether ${filing.saleId} is already filed '
          '(no device SDC id yet) — posting it.');
      return null;
    }
    final answer = await vsdc.post('${work.vsdcUrl}${work.lookupPath}', {
      'tpin': work.tpin,
      'bhfId': work.bhfId,
      'invcSdcId': sdcId,
      'cisInvcNo': cisInvcNo,
    });
    if (!answer.ok) return null;
    final data = answer.data;
    final rcptNo = (data?['rcptNo'] as num?)?.toInt() ?? 0;
    if (rcptNo <= 0) return null;
    return data;
  }

  Future<ZraWork?> _ask({bool probe = false}) async {
    try {
      final res = await api.get('/zra/work', query: probe ? {'limit': 0} : null);
      final map = _mapOf(res);
      if (map == null) return null;
      return ZraWork.fromJson(map);
    } on ApiException catch (e) {
      // 403 is the ordinary answer for a signed-in user without `sales:perform`
      // and is not an error worth showing anybody.
      if (e.statusCode == 403) {
        _emit(_status.copyWith(phase: ZraPhase.off));
        return null;
      }
      log.d('ZRA: could not ask for work — ${e.message}');
      return null;
    } catch (e) {
      log.d('ZRA: could not ask for work — $e');
      return null;
    }
  }

  Future<void> _report(
    String filingId, {
    String? resultCd,
    String? resultMsg,
    Map<String, dynamic>? data,
    String? transportError,
    String? followUpError,
  }) async {
    try {
      await api.post('/zra/work', body: {
        'filingId': filingId,
        'resultCd': ?resultCd,
        'resultMsg': ?resultMsg,
        'data': ?data,
        'transportError': ?transportError,
        'followUpError': ?followUpError,
      });
    } catch (e) {
      // The filing is already claimed on the server and its claim expires on
      // its own, so it will be handed out again. Nothing to recover here; the
      // worst case is one more attempt against a VSDC that will answer with
      // the receipt it already issued, and the lookup above catches that.
      log.w('ZRA: could not report filing $filingId — $e');
    }
  }

  void _emit(ZraStatus next) {
    if (_disposed) return;
    _status = next;
    _ctrl.add(next);
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    await _ctrl.close();
  }
}

/* ──────────────────────────── outcome of one filing ────────────────────────── */

sealed class _Outcome {
  const _Outcome();
}

class _Filed extends _Outcome {
  const _Filed({required this.data, this.followUpError, this.recovered = false});
  final Map<String, dynamic> data;
  final String? followUpError;

  /// True when the invoice was found already at ZRA rather than filed now.
  final bool recovered;
}

class _Refused extends _Outcome {
  const _Refused({required this.resultCd, required this.resultMsg});
  final String resultCd;
  final String resultMsg;
}

class _Unreachable extends _Outcome {
  const _Unreachable(this.reason);
  final String reason;
}

Map<String, dynamic>? _mapOf(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return value.cast<String, dynamic>();
  return null;
}

String? _trimmed(dynamic value) {
  if (value == null) return null;
  final s = '$value'.trim();
  return s.isEmpty ? null : s;
}
