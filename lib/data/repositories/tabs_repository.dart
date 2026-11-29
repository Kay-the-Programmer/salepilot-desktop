import '../api/api_client.dart';
import '../models/open_tab.dart';

/// Open bills (restaurants, bars, cafes).
///
/// Deliberately ONLINE ONLY, unlike everything else in this app.
///
/// A bill is shared between the tills on the floor: the waiter who opened
/// Table 4 is not the only person who will add to it or take its money. Put a
/// bill through the offline queue and two tills would each hold their own idea
/// of what the table owes, then replay those edits in whatever order the
/// network allowed — and the table would be charged from one of them. A clear
/// "you need a connection for bills" is far better than a quietly wrong bill.
///
/// Ordinary offline SALES are untouched and still queue exactly as before; the
/// local held-sales table remains for parking a cart without a connection.
class TabsRepository {
  TabsRepository({required this.api});
  final ApiClient api;

  static const _base = '/hospitality/tabs';

  Future<List<OpenTab>> list({String status = 'live'}) async {
    final res = await api.get(_base, query: {'status': status});
    if (res is! List) return const [];
    return res
        .map((e) => OpenTab.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<OpenTab> get(String id) async => _one(await api.get('$_base/$id'));

  /// Open a bill, optionally with its first round already on it. One call
  /// because a waiter takes the table name and the order together, and two
  /// round trips on a weak connection is how you get an empty "Table 4"
  /// nobody can explain.
  Future<OpenTab> open({
    required String label,
    List<Map<String, dynamic>> items = const [],
    String? note,
  }) async =>
      _one(await api.post(_base, body: {
        'label': label,
        if (items.isNotEmpty) 'items': items,
        if (note != null && note.isNotEmpty) 'note': note,
      }));

  Future<OpenTab> addItems(String id, List<Map<String, dynamic>> items) async =>
      _one(await api.post('$_base/$id/items', body: {'items': items}));

  Future<OpenTab> setItemQuantity(String id, String itemId, double quantity) async =>
      _one(await api.patch('$_base/$id/items/$itemId', body: {'quantity': quantity}));

  /// Claim a bill before posting its sale. Exactly one till wins; the others
  /// get a 409. Always paired with [release] on failure, or the bill is
  /// stranded mid-payment with nobody able to add to it or pay it.
  Future<OpenTab> claim(String id) async => _one(await api.post('$_base/$id/claim'));

  Future<OpenTab> release(String id) async => _one(await api.post('$_base/$id/release'));

  /// The sale went through; file the bill against it.
  Future<OpenTab> close(String id, String saleId) async =>
      _one(await api.post('$_base/$id/close', body: {'saleId': saleId}));

  /// Write a bill off unpaid — a walkout, or a mis-keyed order. Needs a reason
  /// and is recorded against the user; manager permission only, so a waiter's
  /// call is refused by the server with a 403.
  Future<OpenTab> voidTab(String id, String reason) async =>
      _one(await api.post('$_base/$id/void', body: {'reason': reason}));

  static OpenTab _one(dynamic res) {
    if (res is Map) return OpenTab.fromJson(Map<String, dynamic>.from(res));
    throw ApiException(null, 'Unexpected response for a bill');
  }
}
