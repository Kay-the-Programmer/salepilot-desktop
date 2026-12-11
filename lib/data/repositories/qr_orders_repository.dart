import '../api/api_client.dart';
import '../models/customer_order.dart';

/// Orders customers send in from their own phones, and the codes they scan.
///
/// ONLINE ONLY, for the same reason bills are (see [TabsRepository]): an order
/// belongs to the floor, not to this machine. Queued offline, an "accept"
/// would replay twenty minutes later and take an order the kitchen never saw,
/// while the table was told all evening that it was coming. A plain "you need
/// a connection for table orders" is far better. Ordinary selling is
/// untouched and still works offline.
class QrOrdersRepository {
  QrOrdersRepository({required this.api});
  final ApiClient api;

  static const _base = '/qr-ordering';

  // --- The queue -------------------------------------------------------

  /// Orders to show the till. 'live' is pending plus accepted: an order a
  /// colleague has already taken stays on the screen rather than vanishing
  /// and leaving two people wondering where it went.
  Future<List<CustomerOrder>> listOrders({String status = 'live'}) async {
    final res = await api.get('$_base/orders', query: {'status': status});
    if (res is! List) return const [];
    return res
        .map((e) => CustomerOrder.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Take an order.
  ///
  /// [intoTab] true puts its lines on the table's bill, merging with one
  /// already open for that table — what a venue running bills wants, and what
  /// this app does. False takes the order without a bill, for a till that is
  /// ringing it up now; that path then calls [fulfill] with the sale.
  ///
  /// Returns the order and the bill it landed on, if any.
  Future<({CustomerOrder order, String? tabId})> accept(
    String id, {
    bool intoTab = true,
  }) async {
    final res = await api.post('$_base/orders/$id/accept', body: {'intoTab': intoTab});
    if (res is! Map) throw ApiException(null, 'Unexpected response for an order');
    final map = Map<String, dynamic>.from(res);
    return (
      order: CustomerOrder.fromJson(Map<String, dynamic>.from(map['order'] as Map)),
      tabId: map['tabId']?.toString(),
    );
  }

  /// Say no, with a reason — the customer reads it on their phone, so "kitchen
  /// closed" saves them waiting for food that is not coming.
  Future<CustomerOrder> reject(String id, String reason) async =>
      _one(await api.post('$_base/orders/$id/reject', body: {'reason': reason}));

  /// Hand an accepted order back to the queue. Only possible while it is not
  /// on a bill; once it is, the bill is where it lives.
  Future<CustomerOrder> release(String id) async =>
      _one(await api.post('$_base/orders/$id/release'));

  /// Sold, against this sale. Only needed on the no-bill path: when the order
  /// went onto a bill, closing that bill marks it sold in the same
  /// transaction, so nothing here can leave the two disagreeing.
  Future<CustomerOrder> fulfill(String id, String saleId) async =>
      _one(await api.post('$_base/orders/$id/fulfill', body: {'saleId': saleId}));

  // --- Codes and settings ----------------------------------------------

  Future<({List<QrOrderCode> codes, QrOrderSettings settings})> listCodes() async {
    final res = await api.get('$_base/codes');
    final map = res is Map ? Map<String, dynamic>.from(res) : <String, dynamic>{};
    final raw = map['codes'];
    return (
      codes: raw is List
          ? raw
              .map((e) => QrOrderCode.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList()
          : const <QrOrderCode>[],
      settings: QrOrderSettings.fromJson(
        map['settings'] is Map
            ? Map<String, dynamic>.from(map['settings'] as Map)
            : const {},
      ),
    );
  }

  /// One label, or a batch — a venue setting this up has twelve tables.
  /// Labels already in use come back in `skipped` rather than failing the lot.
  Future<({List<QrOrderCode> codes, List<String> skipped})> createCodes(
    List<String> labels,
  ) async {
    final res = await api.post('$_base/codes', body: {'labels': labels});
    final map = res is Map ? Map<String, dynamic>.from(res) : <String, dynamic>{};
    final raw = map['codes'];
    final skipped = map['skipped'];
    return (
      codes: raw is List
          ? raw
              .map((e) => QrOrderCode.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList()
          : const <QrOrderCode>[],
      skipped: skipped is List ? skipped.map((e) => e.toString()).toList() : const <String>[],
    );
  }

  /// Rename, retire or bring back. The token never changes, so a poster that
  /// is already taped to a table keeps working.
  Future<QrOrderCode> updateCode(String id, {String? label, bool? active}) async {
    final res = await api.patch('$_base/codes/$id', body: {
      'label': ?label,
      'active': ?active,
    });
    if (res is Map && res['code'] is Map) {
      return QrOrderCode.fromJson(Map<String, dynamic>.from(res['code'] as Map));
    }
    throw ApiException(null, 'Unexpected response for a code');
  }

  Future<QrOrderSettings> getSettings() async =>
      _settings(await api.get('$_base/settings'));

  /// Only the fields passed are written, so a till that knows about one of
  /// them cannot blank the rest.
  Future<QrOrderSettings> saveSettings({
    bool? enabled,
    String? welcomeMessage,
    bool? showPoints,
    double? birthdayDiscountPercent,
    int? birthdayWindowDays,
  }) async =>
      _settings(await api.put('$_base/settings', body: {
        'enabled': ?enabled,
        'welcomeMessage': ?welcomeMessage,
        'showPoints': ?showPoints,
        'birthdayDiscountPercent': ?birthdayDiscountPercent,
        'birthdayWindowDays': ?birthdayWindowDays,
      }));

  // --- Offers and members ----------------------------------------------

  Future<({List<StorePromotion> promotions, int optedInMembers, int memberCount})>
      listPromotions() async {
    final res = await api.get('$_base/promotions');
    final map = res is Map ? Map<String, dynamic>.from(res) : <String, dynamic>{};
    final raw = map['promotions'];
    return (
      promotions: raw is List
          ? raw
              .map((e) => StorePromotion.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList()
          : const <StorePromotion>[],
      optedInMembers: int.tryParse('${map['optedInMembers'] ?? 0}') ?? 0,
      memberCount: int.tryParse('${map['memberCount'] ?? 0}') ?? 0,
    );
  }

  Future<StorePromotion> createPromotion({
    required String title,
    String? body,
    double? discountPercent,
  }) async =>
      _promotion(await api.post('$_base/promotions', body: {
        'title': title,
        if (body != null && body.isNotEmpty) 'body': body,
        'discountPercent': ?discountPercent,
      }));

  Future<StorePromotion> updatePromotion(
    String id, {
    String? title,
    String? body,
    bool? active,
  }) async =>
      _promotion(await api.patch('$_base/promotions/$id', body: {
        'title': ?title,
        'body': ?body,
        'active': ?active,
      }));

  /// Text the offer to members who agreed to hear about them. Returns how many
  /// it went to.
  Future<int> notifyPromotion(String id) async {
    final res = await api.post('$_base/promotions/$id/notify');
    if (res is Map) return int.tryParse('${res['sent'] ?? 0}') ?? 0;
    return 0;
  }

  Future<List<QrMember>> listMembers() async {
    final res = await api.get('$_base/members');
    if (res is! List) return const [];
    return res
        .map((e) => QrMember.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  // --- Plumbing --------------------------------------------------------

  static CustomerOrder _one(dynamic res) {
    if (res is Map && res['order'] is Map) {
      return CustomerOrder.fromJson(Map<String, dynamic>.from(res['order'] as Map));
    }
    throw ApiException(null, 'Unexpected response for an order');
  }

  static QrOrderSettings _settings(dynamic res) {
    if (res is Map && res['settings'] is Map) {
      return QrOrderSettings.fromJson(Map<String, dynamic>.from(res['settings'] as Map));
    }
    throw ApiException(null, 'Unexpected response for those settings');
  }

  static StorePromotion _promotion(dynamic res) {
    if (res is Map && res['promotion'] is Map) {
      return StorePromotion.fromJson(Map<String, dynamic>.from(res['promotion'] as Map));
    }
    throw ApiException(null, 'Unexpected response for an offer');
  }
}
