import 'package:flutter_test/flutter_test.dart';

import 'package:salepilot_desktop/core/reorder.dart';
import 'package:salepilot_desktop/data/models/product.dart';
import 'package:salepilot_desktop/data/models/store_settings.dart';

/// The reorder rule, pinned to the SERVER's own numbers.
///
/// Every case in the first four groups is lifted from
/// `s-back/tests/reorder.test.mjs`, case for case, so a divergence shows up as
/// a failing assertion rather than as a shopkeeper being told "low stock" on
/// one screen and "nothing to reorder" on the next.
bool low(Object? stock, Object? reorderPoint, Object? storeThreshold) => isLow(
  stock: stock,
  reorderPoint: reorderPoint,
  storeThreshold: storeThreshold,
);

double qty(
  Object? stock,
  Object? reorderPoint,
  Object? storeThreshold, {
  Object? safetyStock,
  Object? unitsPerCarton,
  String? unitOfMeasure,
}) => reorderQuantity(
  stock: stock,
  reorderPoint: reorderPoint,
  storeThreshold: storeThreshold,
  safetyStock: safetyStock,
  unitsPerCarton: unitsPerCarton,
  unitOfMeasure: unitOfMeasure,
);

void main() {
  group('threshold', () {
    test('own reorder point wins', () => expect(thresholdFor(8, 3), 8));

    test('no reorder point falls back to the store threshold',
        () => expect(thresholdFor(null, 3), 3));

    test('zero reorder point counts as unset', () {
      // The server stores an unset reorder point as 0 as often as null, so
      // `!= null` is not the same test as `> 0`.
      expect(thresholdFor(0, 3), 3);
    });

    test('neither set falls back to five',
        () => expect(thresholdFor(null, null), fallbackThreshold));

    test('postgres numerics arriving as strings', () {
      expect(thresholdFor('10.000', '4'), 10);
    });

    test('rubbish reads as unset rather than as zero', () {
      // Mirrors `Number(x) || 0` on the server: a bad value must not make
      // every product look well-stocked.
      expect(thresholdFor('abc', null), fallbackThreshold);
      expect(thresholdFor(double.nan, null), fallbackThreshold);
      expect(thresholdFor('', ''), fallbackThreshold);
    });
  });

  group('isLow', () {
    test('at the threshold is low', () => expect(low(5, 5, 0), isTrue));

    test('above the threshold is not', () => expect(low(6, 5, 0), isFalse));

    test('uses the store threshold when the product has none',
        () => expect(low(3, null, 4), isTrue));

    test('the old rule missed this: no own reorder point, stock 2', () {
      // Desktop answered false here in six places, and Android answered on a
      // hard-coded 5 it could not be told to change.
      expect(low(2, 0, null), isTrue);
    });
  });

  group('reorderQuantity', () {
    test('tops up to twice the threshold', () => expect(qty(2, 5, 0), 8));

    test('safety stock raises the target when larger', () {
      expect(qty(2, 5, 0, safetyStock: 10), 13);
    });

    test('out of stock with a store threshold',
        () => expect(qty(0, null, 5), 10));

    test('rounds up to whole cartons', () {
      expect(qty(2, 5, 0, unitsPerCarton: 12), 12);
    });

    test('several cartons', () {
      expect(qty(0, 20, 0, unitsPerCarton: 12), 48);
    });

    test('a carton of one changes nothing', () {
      expect(qty(2, 5, 0, unitsPerCarton: 1), 8);
    });

    test('weighed goods keep two decimals', () {
      expect(qty(1.25, 3, 0, unitOfMeasure: 'kg'), 4.75);
    });

    test('weighed goods ignore cartons', () {
      expect(qty(1.25, 3, 0, unitOfMeasure: 'kg', unitsPerCarton: 10), 4.75);
    });

    test('never below one unit', () => expect(qty(50, 5, 0), 1));

    test('negative stock still orders enough', () => expect(qty(-3, 5, 0), 13));
  });

  group('what the till actually asks', () {
    Product product({double stock = 8, double? reorderPoint}) => Product(
      id: 'p1',
      name: 'Sugar',
      sku: 'SUG',
      price: 10,
      stock: stock,
      status: 'active',
      reorderPoint: reorderPoint,
    );

    test('a product with its own reorder point is judged on it', () {
      expect(low(product(stock: 8).stock, 10, 5), isTrue);
    });

    test('a product without one is judged on the shop default', () {
      // Six places on this till compared `reorderPoint != null && stock <=
      // reorderPoint`, so this product was NEVER low whatever the shop set.
      final p = product(stock: 8);
      expect(low(p.stock, p.reorderPoint, 10), isTrue);
      expect(low(p.stock, p.reorderPoint, 5), isFalse);
    });

    test('and on five when the shop has set nothing either', () {
      final p = product(stock: 5);
      expect(low(p.stock, p.reorderPoint, 0), isTrue);
    });

    test('the shop default is read off the settings the server sends', () {
      // StoreSettings had no such field at all, which is WHY the till could
      // only compare against a product's own reorder point: there was nothing
      // to fall back to.
      final settings = StoreSettings.fromJson(const {
        'lowStockThreshold': 12,
      });
      expect(settings.lowStockThreshold, 12);

      final snake = StoreSettings.fromJson(const {
        'low_stock_threshold': 7,
      });
      expect(snake.lowStockThreshold, 7);

      // Unset reads as 0, which core/reorder turns into its own fallback.
      expect(StoreSettings.fromJson(const {}).lowStockThreshold, 0);
      expect(thresholdFor(null, StoreSettings.fromJson(const {}).lowStockThreshold),
          fallbackThreshold);
    });
  });
}
