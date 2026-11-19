import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/app_providers.dart';
import 'package:salepilot_desktop/data/api/api_client.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/models/user.dart';
import 'package:salepilot_desktop/data/repositories/auth_repository.dart';
import 'package:salepilot_desktop/features/auth/auth_controller.dart';
import 'package:salepilot_desktop/features/pos/pos_data_controller.dart';

/// Lets the test put a session — and so a store — in place without a server.
class _TestAuth extends AuthController {
  _TestAuth(super.repo);

  void signInTo(String? storeId) {
    state = AuthState(
      session: AuthSession(
        user: AppUser(
          id: 'u1',
          name: 'Till',
          email: 'till@example.com',
          role: 'admin',
          currentStoreId: storeId,
        ),
        token: 'token',
      ),
    );
  }
}

/// The till's cache is scoped per store, so the signed-in store decides which
/// database every repository reads. The POS controller takes its streams once
/// and latches them, which used to leave it subscribed to whichever database
/// was open when the screen first mounted — the signed-out scratch file, before
/// the session finished restoring. The grid then stayed empty for good while
/// the inventory list, which watches the provider and re-subscribes on its own,
/// showed the whole catalog. That split is the bug these guard.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late ProviderContainer container;
  final dbs = <String, AppDatabase>{};

  tearDown(() async {
    container.dispose();
    for (final db in dbs.values) {
      await db.close();
    }
    dbs.clear();
  });

  /// Serves whatever [catalog] currently returns on `/products`, and an empty
  /// list everywhere else so the other pulls are harmless. The payload is read
  /// per request, so a test can change what the server holds mid-run.
  Future<String> serve(List<Map<String, Object>> Function() catalog) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      req.response.headers.contentType = ContentType.json;
      final body =
          req.uri.path.endsWith('/products') ? catalog() : const <Object>[];
      req.response.write(jsonEncode(body));
      await req.response.close();
    });
    return 'http://${server.address.host}:${server.port}/api';
  }

  Map<String, Object> item(String id, String name) => {
        'id': id,
        'name': name,
        'sku': 'SKU-$id',
        'price': 15,
        'stock': 7,
        'status': 'active',
      };

  /// One in-memory database per store, exactly as the real provider hands out
  /// one file per store.
  AppDatabase dbFor(String? storeId) => dbs.putIfAbsent(
        storeId ?? '(signed-out)',
        () => AppDatabase.forTesting(NativeDatabase.memory()),
      );

  ProviderContainer containerFor(String base) => ProviderContainer(overrides: [
        // Mirrors the real appDatabaseProvider: scoped to the signed-in store.
        appDatabaseProvider.overrideWith((ref) {
          final storeId = ref.watch(
            authStateProvider.select((s) => s.session?.user.currentStoreId),
          );
          return dbFor(storeId);
        }),
        apiClientProvider.overrideWithValue(
          ApiClient(baseUrl: base, tokenProvider: () async => 'token'),
        ),
        authStateProvider.overrideWith(
          (ref) => _TestAuth(ref.watch(authRepositoryProvider)),
        ),
      ]);

  /// Waits until the grid holds what we expect, so the test never depends on
  /// how long an HTTP round trip and a drift write happen to take.
  Future<List<String>> settle(
    ProviderContainer c,
    bool Function(List<String> names) done,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    var names = <String>[];
    while (DateTime.now().isBefore(deadline)) {
      names = c.read(posDataProvider).products.map((p) => p.name).toList();
      if (done(names)) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return names;
  }

  test('the till picks up the store that signs in after it opened', () async {
    // Signed out there is no catalog to be had — the real server answers 401.
    var catalog = <Map<String, Object>>[];
    final base = await serve(() => catalog);
    container = containerFor(base);

    // The till opens while the session is still being restored: no store yet,
    // so the streams bind to the signed-out database, which holds nothing.
    await container.read(posDataProvider.notifier).initialize();
    expect(container.read(posDataProvider).products, isEmpty,
        reason: 'signed out, so there is no catalog to show yet');

    // The session resolves. Every repository is rebuilt onto the store's own
    // database, and the till has to follow it there.
    catalog = [item('p1', 'Cola')];
    (container.read(authStateProvider.notifier) as _TestAuth)
        .signInTo('store-A');

    final names = await settle(container, (n) => n.contains('Cola'));
    expect(names, contains('Cola'),
        reason: "the till must re-subscribe to the signed-in store's database");
  });

  test('switching stores shows the incoming catalog, not the old one',
      () async {
    var catalog = [item('p1', 'Cola')];
    final base = await serve(() => catalog);
    container = containerFor(base);

    final auth = container.read(authStateProvider.notifier) as _TestAuth;
    auth.signInTo('store-A');
    await container.read(posDataProvider.notifier).initialize();
    expect(await settle(container, (n) => n.contains('Cola')),
        contains('Cola'));

    // Store B is a different database and a different catalog.
    catalog = [item('p2', 'Fanta')];
    auth.signInTo('store-B');

    final names = await settle(container, (n) => n.contains('Fanta'));
    expect(names, contains('Fanta'));
    expect(names, isNot(contains('Cola')),
        reason: "store A's catalog must never show under store B");
  });
}
