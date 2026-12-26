import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/core/phone.dart';
import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/models/product.dart';
import 'package:salepilot_desktop/data/models/user.dart';
import 'package:salepilot_desktop/data/repositories/auth_repository.dart';
import 'package:salepilot_desktop/data/services/usage_beacon.dart';
import 'package:salepilot_desktop/data/storage/secure_store.dart';
import 'package:salepilot_desktop/features/auth/auth_controller.dart';
import 'package:salepilot_desktop/features/pos/cart_controller.dart';

class _Store implements SecureStore {
  String? token;
  String? user;
  @override
  Future<String?> readToken() async => token;
  @override
  Future<void> writeToken(String t) async => token = t;
  @override
  Future<String?> readUserJson() async => user;
  @override
  Future<void> writeUserJson(String u) async => user = u;
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}

/// Answers each path from [replies]; an [ApiException] there is thrown.
class _Api extends ApiClient {
  _Api(this.replies) : super(tokenProvider: () async => null);
  final Map<String, Object?> replies;
  final sent = <(String, Object?)>[];

  Object? _answer(String path, Object? body) {
    sent.add((path, body));
    final r = replies[path];
    if (r is ApiException) throw r;
    return r;
  }

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async => _answer(path, query);
  @override
  Future<dynamic> post(String path, {Object? body, Map<String, String>? headers}) async =>
      _answer(path, body);
}

Product _p(Map<String, dynamic> extra) => Product.fromJson(
    {'id': 'p1', 'name': 'Flour', 'sku': 'F', 'price': 10, 'stock': 5, ...extra});

void main() {
  test('the till refuses an ingredient, and says what to sell instead', () {
    final cart = CartController();
    expect(cart.addProduct(_p({'itemKind': 'ingredient'})), contains('cooked, not sold'));
    expect(cart.addProduct(_p({'itemKind': 'stock'})), isNull);
    expect(_p({}).sellsAtTill, isTrue);
    expect(_p({'itemKind': 'ingredient'}).toJson()['itemKind'], 'ingredient');
  });

  test('a member card is read whatever Caps Lock says', () {
    expect(memberCardNumber('SPM1:260977123456'), '260977123456');
    expect(memberCardNumber('spm1:260977123456'), '260977123456');
    expect(memberCardNumber('SPM1:12'), '');
    expect(memberCardNumber('6001234567890'), isNull);
    expect(samePhone('0977 123 456', '+260977123456'), isTrue);
    expect(samePhone('', ''), isFalse);
  });

  test('only somebody who could own a shop is asked to open one', () {
    AppUser u(String role, [String? store]) =>
        AppUser(id: 'u', name: 'n', email: 'e', role: role, currentStoreId: store);
    expect(u('staff').needsStoreSetup, isTrue);
    expect(u('admin', 's1').needsStoreSetup, isFalse);
    expect(u('superadmin').needsStoreSetup, isFalse);
    expect(u('customer').needsStoreSetup, isFalse);
  });

  group('signing in', () {
    test('an unconfirmed email asks for the code instead of failing', () async {
      final api = _Api({
        '/auth/login': ApiException(403, 'Verify', body: {'code': 'EMAIL_NOT_VERIFIED', 'email': 'a@b.c'}),
      });
      final auth = AuthController(AuthRepository(api: api, store: _Store()));
      await auth.login('a@b.c', 'pw');
      expect(auth.state.unverifiedEmail, 'a@b.c');
      expect(auth.state.error, isNull);
      expect(auth.state.loading, isFalse);
    });

    test('any other refusal is still an error', () async {
      final api = _Api({'/auth/login': ApiException(403, 'Suspended', body: {'message': 'Suspended'})});
      final auth = AuthController(AuthRepository(api: api, store: _Store()));
      await auth.login('a@b.c', 'pw');
      expect(auth.state.unverifiedEmail, isNull);
      expect(auth.state.error, 'Suspended');
    });

    test('opening a shop puts the account in it', () async {
      final api = _Api({
        '/auth/login': {'id': 'u', 'name': 'n', 'email': 'e', 'role': 'staff', 'token': 't'},
        '/stores/check-name': {'exists': false},
        '/stores/register': {'store': {'id': 's1'}},
        '/auth/me': {'id': 'u', 'name': 'n', 'email': 'e', 'role': 'admin', 'currentStoreId': 's1'},
      });
      final auth = AuthController(AuthRepository(api: api, store: _Store()));
      await auth.login('e', 'pw');
      expect(auth.state.session!.user.needsStoreSetup, isTrue);
      expect(
          await auth.registerStore(name: 'Shop', businessTypes: ['cafe'], phone: ' ', referralCode: 'ab12'),
          isTrue);
      expect(auth.state.session!.user.needsStoreSetup, isFalse);
      expect(auth.state.session!.user.canPerformSales, isTrue);
      expect(auth.state.session!.token, 't');
      final body = api.sent.firstWhere((s) => s.$1 == '/stores/register').$2 as Map;
      expect(body, {'name': 'Shop', 'businessTypes': ['cafe'], 'referralCode': 'AB12'});
    });

    test('a payment the operator records reaches a cashier already signed in', () async {
      Map<String, Object?> me(String status, int days) => {
            'id': 'u', 'name': 'n', 'email': 'e', 'role': 'staff', 'currentStoreId': 's1',
            'storeStatus': 'active', 'subscriptionStatus': status,
            'subscriptionEndsAt': DateTime.now().add(Duration(days: days)).toIso8601String(),
          };
      final api = _Api({'/auth/login': {...me('trial', 2), 'token': 't'}});
      final auth = AuthController(AuthRepository(api: api, store: _Store()));
      await auth.login('e', 'pw');
      expect(auth.state.session!.user.subscriptionStatus, 'trial');

      api.replies['/auth/me'] = me('active', 32);
      await auth.refreshSubscription();
      expect(auth.state.session!.user.subscriptionStatus, 'active');

      // Nothing new: the screens must not be rebuilt every minute.
      final before = auth.state;
      await auth.refreshSubscription();
      expect(identical(auth.state, before), isTrue);

      api.replies['/auth/me'] = {...me('active', 32), 'storeStatus': 'suspended'};
      await auth.refreshSubscription();
      expect(auth.state.session!.user.storeStatus, 'suspended');
    });

    test('an answer that arrives after signing out changes nothing', () async {
      final store = _Store();
      final api = _Api({
        '/auth/login': {'id': 'u', 'role': 'staff', 'token': 't'},
        '/auth/me': {'id': 'u', 'role': 'staff'},
      });
      final auth = AuthController(AuthRepository(api: api, store: store));
      await auth.login('e', 'pw');
      final late = auth.refreshSubscription();
      auth.clear();
      await late;
      expect(auth.state.isAuthed, isFalse);
    });

    test('a taken name is caught before anything is created', () async {
      final api = _Api({
        '/auth/login': {'id': 'u', 'role': 'staff', 'token': 't'},
        '/stores/check-name': {'exists': true},
      });
      final auth = AuthController(AuthRepository(api: api, store: _Store()));
      await auth.login('e', 'pw');
      expect(await auth.registerStore(name: 'Shop', businessTypes: ['cafe']), isFalse);
      expect(auth.state.error, contains('already exists'));
      expect(api.sent.any((s) => s.$1 == '/stores/register'), isFalse);
    });
  });

  test('a visit is counted once in five minutes, and a failure is silent', () async {
    var now = DateTime(2026, 12, 19, 9);
    final api = _Api({'/analytics/app-open': ApiException(null, 'offline')});
    final beacon = UsageBeacon(api: api, now: () => now);
    beacon.opened('pos');
    beacon.opened('pos');
    beacon.opened('inv');
    now = now.add(const Duration(minutes: 6));
    beacon.opened('pos');
    await Future<void>.delayed(Duration.zero);
    expect(api.sent.map((s) => (s.$2 as Map)['app']), ['pos', 'inv', 'pos']);
    expect((api.sent.first.$2 as Map)['client'], 'windows');
  });
}
