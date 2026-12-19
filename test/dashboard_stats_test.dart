import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/data/db/app_database.dart';
import 'package:salepilot_desktop/data/models/product.dart';
import 'package:salepilot_desktop/features/dashboard/dashboard_controller.dart';

// Fixed "now" so windows are deterministic: Sunday 2026-07-19 14:00 local.
final _now = DateTime(2026, 7, 19, 14);

SaleRow _sale({
  required String id,
  required DateTime ts,
  required double total,
  double tax = 0,
  double discount = 0,
  double? subtotal,
  String? fulfillmentStatus,
  List<Map<String, dynamic>> cart = const [],
}) {
  return SaleRow(
    transactionId: id,
    timestamp: ts.toIso8601String(),
    payloadJson: jsonEncode({
      'tax': tax,
      'discount': discount,
      'subtotal': ?subtotal,
      'fulfillmentStatus': ?fulfillmentStatus,
      'total': total,
      'cart': cart,
    }),
    total: total,
    synced: 1,
  );
}

Map<String, dynamic> _line(String productId,
    {required double price, required double qty, double? cost}) {
  return {
    'productId': productId,
    'name': 'Product $productId',
    'price': price,
    'quantity': qty,
    'costPrice': ?cost,
  };
}

Product _product(String id, {double? costPrice, double stock = 10}) => Product(
      id: id,
      name: 'Product $id',
      sku: 'SKU-$id',
      price: 100,
      stock: stock,
      status: 'active',
      costPrice: costPrice,
    );

void main() {
  test('today: revenue is net of tax, profit uses line costs, avg sale', () {
    final sales = [
      // Today: 115 total incl. 15 tax → 100 net. Cost 40 → profit 60.
      _sale(
        id: 't1',
        ts: _now.subtract(const Duration(hours: 2)),
        total: 115,
        tax: 15,
        cart: [_line('a', price: 50, qty: 2, cost: 20)],
      ),
      // Today: no tax, 50 net, no recorded line cost → counts as 0 cost,
      // exactly as the server's COGS does (no fallback to today's cost).
      _sale(
        id: 't2',
        ts: _now.subtract(const Duration(hours: 1)),
        total: 50,
        cart: [
          {'productId': 'b', 'name': 'B', 'price': 50, 'quantity': 1},
        ],
      ),
      // Yesterday, earlier in the day than now: inside the comparison slice.
      _sale(id: 'y1', ts: _now.subtract(const Duration(days: 1, hours: 1)), total: 80),
      // Yesterday, LATER in the day than now: outside the slice — today is
      // compared with the same part of yesterday, not all of it.
      _sale(id: 'y2', ts: _now.subtract(const Duration(hours: 23)), total: 999),
    ];
    final products = [_product('a', costPrice: 20), _product('b', costPrice: 10)];

    final stats = computeDashboardStats(
        sales, products, DashboardRange.today, nowOverride: _now);

    expect(stats.revenue, 150); // 100 + 50, excl. tax
    expect(stats.taxTotal, 15);
    expect(stats.count, 2);
    expect(stats.profit, 110); // 150 − (20×2 + 0)
    expect(stats.averageSale, 75);
    expect(stats.previousRevenue, 80);
    expect(stats.changePct, closeTo(87.5, 0.01)); // (150−80)/80
    // Hourly series: midnight..now.hour inclusive.
    expect(stats.series.length, _now.hour + 1);
    expect(stats.series[_now.hour - 2].revenue, 100);
  });

  test('this month compares with the same days of last month, as the web does', () {
    // _now is 19 July 14:00. The comparison is 1 June 00:00 → 19 June 14:00.
    final sales = [
      _sale(id: 'jul', ts: DateTime(2026, 7, 2, 9), total: 100),
      _sale(id: 'jun-in', ts: DateTime(2026, 6, 10, 9), total: 40),
      // Late June is NOT part of "days 1–19 of last month".
      _sale(id: 'jun-out', ts: DateTime(2026, 6, 25, 9), total: 500),
    ];
    final stats = computeDashboardStats(
        sales, const [], DashboardRange.thisMonth, nowOverride: _now);
    expect(stats.revenue, 100);
    expect(stats.previousRevenue, 40);
  });

  test('week window includes 7 days and compares with the prior 7', () {
    final sales = [
      _sale(id: 'w1', ts: _now.subtract(const Duration(days: 6)), total: 10),
      _sale(id: 'w2', ts: _now, total: 20),
      _sale(id: 'p1', ts: _now.subtract(const Duration(days: 8)), total: 40),
      _sale(id: 'x1', ts: _now.subtract(const Duration(days: 20)), total: 999),
    ];
    final stats = computeDashboardStats(
        sales, const [], DashboardRange.week, nowOverride: _now);

    expect(stats.revenue, 30);
    expect(stats.count, 2);
    expect(stats.previousRevenue, 40);
    expect(stats.series.length, 7);
    expect(stats.series.first.revenue, 10);
    expect(stats.series.last.revenue, 20);
    // 7-day view labels every point with a weekday letter.
    expect(stats.series.every((p) => p.label.isNotEmpty), true);
  });

  test('discounts, top products and margin are period-scoped', () {
    final sales = [
      _sale(
        id: 'd1',
        ts: _now,
        total: 90,
        discount: 10,
        cart: [
          _line('a', price: 60, qty: 1, cost: 30),
          _line('b', price: 40, qty: 1, cost: 10),
        ],
      ),
      // Outside the 30-day window — must not leak into top products.
      _sale(
        id: 'old',
        ts: _now.subtract(const Duration(days: 45)),
        total: 500,
        cart: [_line('c', price: 500, qty: 1, cost: 100)],
      ),
    ];
    final stats = computeDashboardStats(
        sales, const [], DashboardRange.days30, nowOverride: _now);

    expect(stats.discountTotal, 10);
    expect(stats.topProducts.map((p) => p.productId), ['a', 'b']);
    expect(stats.profit, 50); // 90 − 40 COGS
    expect(stats.marginPct, closeTo(55.6, 0.1));
    expect(stats.series.length, 30);
  });

  test('all time: no previous period, series capped at 90 days', () {
    final sales = [
      _sale(id: 'a1', ts: _now.subtract(const Duration(days: 200)), total: 10),
      _sale(id: 'a2', ts: _now, total: 20),
    ];
    final stats = computeDashboardStats(
        sales, const [], DashboardRange.all, nowOverride: _now);

    expect(stats.revenue, 30); // everything counts
    expect(stats.previousRevenue, isNull);
    expect(stats.changePct, isNull);
    expect(stats.series.length, 90);
  });

  // ── Parity with the server's definitions (s-back reports.controller) ──
  // These pin the rules the web app's figures are built on, so the two apps
  // can't drift apart again.

  test('cancelled sales are excluded, as the server excludes them', () {
    final sales = [
      _sale(id: 'ok', ts: _now, total: 100, subtotal: 100),
      _sale(
        id: 'void',
        ts: _now,
        total: 500,
        subtotal: 500,
        fulfillmentStatus: 'cancelled',
        cart: [_line('p1', price: 500, qty: 1, cost: 300)],
      ),
    ];
    final stats = computeDashboardStats(
        sales, const [], DashboardRange.today, nowOverride: _now);

    expect(stats.revenue, 100);
    expect(stats.count, 1);
    expect(stats.profit, 100); // the cancelled sale's cost is excluded too
  });

  test('revenue is subtotal minus discount, matching the server', () {
    // Server: SUM(subtotal - discount), excluding tax.
    final sales = [
      _sale(id: 's1', ts: _now, total: 109, subtotal: 100, discount: 10, tax: 19),
    ];
    final stats = computeDashboardStats(
        sales, const [], DashboardRange.today, nowOverride: _now);

    expect(stats.revenue, 90);
    expect(stats.discountTotal, 10);
    expect(stats.taxTotal, 19);
  });

  test('inventory is valued at cost only — no retail fallback', () {
    // The server values stock as SUM(stock * cost_price) for active products;
    // a product with no cost contributes nothing.
    final products = [
      _product('p1', costPrice: 4, stock: 10), // 40
      _product('p2', costPrice: null, stock: 7), // 0, not 7 × retail
      _product('p3', costPrice: 2.5, stock: 4), // 10
    ];
    final stats = computeDashboardStats(
        const [], products, DashboardRange.today, nowOverride: _now);

    expect(stats.totalInventoryValue, 50);
  });

  test('archived products are left out of the inventory snapshot', () {
    final archived = Product(
      id: 'x', name: 'Old', sku: 'SKU-x', price: 100, stock: 5,
      status: 'archived', costPrice: 9,
    );
    final stats = computeDashboardStats(
      const [],
      [_product('p1', costPrice: 4, stock: 10), archived],
      DashboardRange.today,
      nowOverride: _now,
    );

    expect(stats.totalInventoryValue, 40);
    expect(stats.totalProducts, 1);
  });

  test('locally computed stats are flagged as not store-wide', () {
    final stats = computeDashboardStats(
        const [], const [], DashboardRange.today, nowOverride: _now);
    expect(stats.storeWide, isFalse);
    expect(stats.copyWith(revenue: 5, storeWide: true).storeWide, isTrue);
  });

  test('empty store yields zeroed stats without errors', () {
    final stats = computeDashboardStats(
        const [], const [], DashboardRange.today, nowOverride: _now);
    expect(stats.revenue, 0);
    expect(stats.profit, 0);
    expect(stats.averageSale, 0);
    expect(stats.topProducts, isEmpty);
    expect(stats.changePct, 0);
  });
}
