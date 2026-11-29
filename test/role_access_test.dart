import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/data/models/user.dart';

/// The desktop app is the shop-floor client: the till and the stockroom.
/// These lock in who may do what, and must stay identical to the web matrix
/// (salepilot/utils/rbac.ts) and the backend (s-back/src/auth/rbac.ts).
AppUser _user(String role) =>
    AppUser(id: 'u1', name: 'Test', email: 't@example.com', role: role);

void main() {
  group('staff', () {
    final staff = _user('staff');

    test('works the register and takes returns', () {
      expect(staff.canPerformSales, isTrue);
      expect(staff.canPerformReturns, isTrue);
    });

    test('may look stock up but never change it', () {
      expect(staff.canViewInventory, isTrue);
      expect(staff.canManageInventory, isFalse);
    });

    test('holds no store-administration rights', () {
      expect(staff.isStoreAdmin, isFalse);
    });
  });

  group('inventory manager', () {
    final manager = _user('inventory_manager');

    test('runs the stockroom', () {
      expect(manager.canViewInventory, isTrue);
      expect(manager.canManageInventory, isTrue);
    });

    test('does not work the till', () {
      // The web matrix gives inventory_manager no `sales:perform`, so the
      // desktop app must not land them on the register either.
      expect(manager.canPerformSales, isFalse);
      expect(manager.canPerformReturns, isFalse);
    });

    test('is not a store administrator', () {
      expect(manager.isStoreAdmin, isFalse);
    });
  });

  group('admin', () {
    final admin = _user('admin');

    test('may use both shop-floor surfaces', () {
      expect(admin.canPerformSales, isTrue);
      expect(admin.canManageInventory, isTrue);
    });

    test('is flagged as a store administrator', () {
      // Only used to word messages — the desktop app carries no admin screens.
      expect(admin.isStoreAdmin, isTrue);
    });
  });

  group('roles with no shop-floor work', () {
    test('customers and suppliers get nothing', () {
      for (final role in ['customer', 'supplier']) {
        final u = _user(role);
        expect(u.hasDesktopAccess, isFalse, reason: '$role should have no desktop surface');
        expect(u.canPerformSales, isFalse);
        expect(u.canViewInventory, isFalse);
        expect(u.canManageInventory, isFalse);
      }
    });

    test('an unknown role is denied by default', () {
      final u = _user('something_new');
      expect(u.hasDesktopAccess, isFalse);
      expect(u.canPerformSales, isFalse);
      expect(u.canViewInventory, isFalse);
      expect(u.canManageInventory, isFalse);
      expect(u.canRecordExpenses, isFalse);
      expect(u.isStoreAdmin, isFalse);
    });
  });

  test('every shop-floor role can reach some surface', () {
    for (final role in ['admin', 'staff', 'inventory_manager', 'superadmin']) {
      expect(_user(role).hasDesktopAccess, isTrue, reason: '$role should land somewhere');
    }
  });
}
