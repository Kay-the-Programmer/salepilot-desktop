import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

import 'package:salepilot_desktop/data/db/app_database.dart';

/// The local cache holds one tenant's data and none of its tables carry a store
/// id, so the FILE is the tenant boundary. A till that has signed into two
/// stores was reading the first store's customers and open invoices while the
/// second was logged in — "Record a payment" listed another store's
/// receivables whenever the server call fell back to the cache.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('database file naming', () {
    test('each store gets its own file', () {
      expect(
        databaseFileNameFor('store-aaa-111'),
        isNot(databaseFileNameFor('store-bbb-222')),
      );
    });

    test('the same store always resolves to the same file', () {
      expect(
        databaseFileNameFor('store-aaa-111'),
        databaseFileNameFor('store-aaa-111'),
      );
    });

    test('no store id can escape the directory or collide with the legacy file', () {
      for (final hostile in const [
        '../../etc/passwd',
        'a/b',
        r'a\b',
        'a b',
        'a:b',
      ]) {
        final name = databaseFileNameFor(hostile);
        expect(name.contains('/'), isFalse, reason: name);
        expect(name.contains(r'\'), isFalse, reason: name);
        expect(name.contains('..'), isFalse, reason: name);
        expect(name, isNot(kLegacyDatabaseFile));
      }
    });

    test('distinct ids stay distinct after sanitising', () {
      // Sanitising must not fold two real stores onto one cache file.
      expect(
        databaseFileNameFor('store-a-1'),
        isNot(databaseFileNameFor('store-a-2')),
      );
    });
  });

  group('cache isolation', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('sp-scope-test'));
    tearDown(() => dir.deleteSync(recursive: true));

    test("one store's cached customers are invisible to another", () async {
      final a = AppDatabase.forTesting(_open(_file(dir, databaseFileNameFor('store-a'))));
      await a.upsertCustomers([
        CustomersCompanion.insert(id: 'cus-a', name: 'Store A Customer'),
      ]);
      await a.close();

      final b = AppDatabase.forTesting(_open(_file(dir, databaseFileNameFor('store-b'))));
      expect(await b.allCustomers(), isEmpty);
      await b.close();
    });

    test("one store's cached open invoices are invisible to another", () async {
      final a = AppDatabase.forTesting(_open(_file(dir, databaseFileNameFor('store-a'))));
      await a.insertSale(SalesCompanion.insert(
        transactionId: 'SALE-A-1',
        timestamp: DateTime.now().toIso8601String(),
        payloadJson: '{"transactionId":"SALE-A-1","total":100,"amountPaid":0}',
        total: 100,
      ));
      expect(await a.recentSales(), hasLength(1));
      await a.close();

      final b = AppDatabase.forTesting(_open(_file(dir, databaseFileNameFor('store-b'))));
      expect(await b.recentSales(), isEmpty);
      await b.close();
    });

    test('reopening the same store still sees its own cache', () async {
      final path = _file(dir, databaseFileNameFor('store-a'));

      final first = AppDatabase.forTesting(_open(path));
      await first.upsertCustomers([
        CustomersCompanion.insert(id: 'cus-a', name: 'Store A Customer'),
      ]);
      await first.close();

      final second = AppDatabase.forTesting(_open(path));
      expect(await second.allCustomers(), hasLength(1));
      await second.close();
    });
  });
}

String _file(Directory dir, String name) => path.join(dir.path, name);

NativeDatabase _open(String filePath) => NativeDatabase(File(filePath));
