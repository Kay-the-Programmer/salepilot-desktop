import 'dart:convert';

import 'package:uuid/uuid.dart';

/// Recognises the second press after "no answer".
///
/// A payment that reached the shop but whose answer was lost looks like a
/// failure, so the person presses Save again, and it used to be recorded
/// twice. The same write sent again within ten minutes now carries the first
/// one's key, and the server answers with what it already did.
class ReplayKeys {
  final _unanswered = <String, ({String key, DateTime at})>{};

  static const _remember = Duration(minutes: 10);

  /// The write's signature, or null when it needs no key: reading, replacing a
  /// value outright, signing in, or one that brought its own.
  String? signature(
    String method,
    String path,
    Object? data,
    Map<String, String>? headers,
  ) {
    if (method != 'POST' && method != 'PATCH') return null;
    if (path.startsWith('/auth')) return null;
    if (headers?.containsKey('X-Idempotency-Key') ?? false) return null;
    if (data != null && data is! Map && data is! List) return null;
    return '$method $path ${jsonEncode(data)}';
  }

  String keyFor(String signature) {
    final last = _unanswered[signature];
    if (last != null && DateTime.now().difference(last.at) < _remember) {
      return last.key;
    }
    return const Uuid().v4();
  }

  /// The server said something: this write is over, and an identical one after
  /// it is a new one.
  void answered(String signature) => _unanswered.remove(signature);

  void unanswered(String signature, String key) =>
      _unanswered[signature] ??= (key: key, at: DateTime.now());
}
