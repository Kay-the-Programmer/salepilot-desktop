import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../core/reorder.dart';
import '../../data/db/app_database.dart';
import '../../data/models/product.dart';
import '../auth/auth_controller.dart';
import '../pos/pos_data_controller.dart';

/// Period filter for the dashboard. All metrics (revenue, profit, average
/// sale, top products, chart) are scoped to the selected range; inventory
/// cards are always a live snapshot.
enum DashboardRange { today, week, days30, thisMonth, all }

extension DashboardRangeLabel on DashboardRange {
  String get label => switch (this) {
        DashboardRange.today => 'Today',
        DashboardRange.week => 'Last 7 days',
        DashboardRange.days30 => 'Last 30 days',
        DashboardRange.thisMonth => 'This month',
        DashboardRange.all => 'All time',
      };
}

/// One point of the revenue chart. [label] is what renders under the axis
/// ('' for points that shouldn't show a label).
class SeriesPoint {
  const SeriesPoint({
    required this.date,
    required this.revenue,
    required this.count,
    this.label = '',
  });
  final DateTime date;
  final double revenue;
  final int count;
  final String label;
}

/// Top-product summary, aggregated client-side from sales payloads.
class ProductSales {
  const ProductSales({
    required this.productId,
    required this.name,
    required this.quantitySold,
    required this.revenue,
  });
  final String productId;
  final String name;
  final double quantitySold;
  final double revenue;
}

/// Everything the dashboard needs in one snapshot.
class DashboardStats {
  const DashboardStats({
    required this.range,
    required this.revenue,
    required this.profit,
    required this.taxTotal,
    required this.discountTotal,
    required this.count,
    required this.previousRevenue,
    required this.series,
    required this.topProducts,
    required this.recentSales,
    required this.lowStockCount,
    required this.outOfStockCount,
    required this.totalProducts,
    required this.totalInventoryValue,
    this.storeWide = false,
  });

  final DashboardRange range;
  /// Net revenue for the period: sale totals minus tax (i.e. net of discount,
  /// excluding tax — the same definition the web reports use).
  final double revenue;
  /// Net revenue minus cost of goods sold (recorded cost per cart line, with
  /// the product's current cost as fallback).
  final double profit;
  final double taxTotal;
  final double discountTotal;
  final int count;
  /// Net revenue of the equal-length window immediately before the period
  /// (null for "all time" — there is no previous window).
  final double? previousRevenue;
  final List<SeriesPoint> series;
  final List<ProductSales> topProducts; // top 5, scoped to the period
  final List<SaleRow> recentSales; // latest 10, regardless of period
  final int lowStockCount;
  final int outOfStockCount;
  final int totalProducts;
  final double totalInventoryValue;

  /// True when revenue/profit came from the server and therefore cover the
  /// WHOLE store; false when they were computed from this device's own sales
  /// because the server was unreachable. The screen says which, so a figure
  /// that can't match the web app is never presented as though it does.
  final bool storeWide;

  DashboardStats copyWith({
    double? revenue,
    double? profit,
    int? count,
    double? previousRevenue,
    bool? storeWide,
  }) =>
      DashboardStats(
        range: range,
        revenue: revenue ?? this.revenue,
        profit: profit ?? this.profit,
        taxTotal: taxTotal,
        discountTotal: discountTotal,
        count: count ?? this.count,
        previousRevenue: previousRevenue ?? this.previousRevenue,
        series: series,
        topProducts: topProducts,
        recentSales: recentSales,
        lowStockCount: lowStockCount,
        outOfStockCount: outOfStockCount,
        totalProducts: totalProducts,
        totalInventoryValue: totalInventoryValue,
        storeWide: storeWide ?? this.storeWide,
      );

  double get averageSale => count == 0 ? 0 : revenue / count;

  double get marginPct => revenue <= 0 ? 0 : (profit / revenue) * 100;

  /// Percent change vs. the previous equal-length period, null when unknowable.
  double? get changePct {
    final prev = previousRevenue;
    if (prev == null) return null;
    if (prev <= 0) return revenue > 0 ? double.infinity : 0;
    return ((revenue - prev) / prev) * 100;
  }
}

final StateProvider<DashboardRange> dashboardRangeProvider =
    StateProvider<DashboardRange>((ref) => DashboardRange.today);

/// Live dashboard data, computed client-side against the local DB so the
/// screen works offline.
///
/// NOTE: this covers only the sales THIS DEVICE recorded — the app pushes sales
/// to the server but never pulls the store's. Use [dashboardStatsProvider],
/// which layers the store-wide figures over this.
final localDashboardStatsProvider = StreamProvider<DashboardStats>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final repo = ref.watch(productsRepositoryProvider);
  final range = ref.watch(dashboardRangeProvider);

  return _combine2(db.watchAllSales(), repo.watchAll(), (sales, products) {
    return computeDashboardStats(
      sales,
      products,
      range,
      storeThreshold:
          ref.watch(posDataProvider).settings?.lowStockThreshold ?? 0,
    );
  });
});

/// Revenue, profit and transaction count for the selected range, straight from
/// the server's `/reports/dashboard` — the same endpoint the web app's figures
/// come from.
///
/// This is the fix for the two apps disagreeing. Recomputing the definition in
/// Dart could only ever approximate it, and it would still be wrong: this
/// device knows about its own sales, not the ones taken on the web POS, on
/// another terminal, or through the online shop. Asking the server is the only
/// way the desktop total can equal the web total.
final remoteDashboardTotalsProvider =
    FutureProvider.autoDispose<RemoteTotals?>((ref) async {
  final api = ref.watch(apiClientProvider);
  final range = ref.watch(dashboardRangeProvider);
  final (start, end) = _rangeDates(range);
  try {
    final res = await api.get('/reports/dashboard', query: {
      'startDate': start,
      'endDate': end,
    });
    // The payload nests the totals under `sales` — the same object the web's
    // stat cards read (components/reports/FilterableStatCard.tsx).
    final sales = (res is Map ? res['sales'] : null);
    if (sales is! Map) return null;
    return RemoteTotals(
      revenue: _num(sales['totalRevenue']),
      // The server calls gross profit "totalProfit" too; either name works.
      profit: _num(sales['grossProfit'] ?? sales['totalProfit']),
      transactions: _num(sales['totalTransactions']).toInt(),
    );
  } catch (_) {
    // Offline, unauthorised, or the endpoint is unavailable — fall back to
    // this device's own numbers rather than showing nothing.
    return null;
  }
});

class RemoteTotals {
  const RemoteTotals({
    required this.revenue,
    required this.profit,
    required this.transactions,
  });
  final double revenue;
  final double profit;
  final int transactions;
}

/// What the dashboard renders: local figures for the inventory snapshot, chart
/// and top products, with revenue/profit/transactions replaced by the server's
/// store-wide numbers whenever they can be fetched.
final dashboardStatsProvider = Provider<AsyncValue<DashboardStats>>((ref) {
  final local = ref.watch(localDashboardStatsProvider);
  final remote = ref.watch(remoteDashboardTotalsProvider);

  return local.whenData((stats) {
    final totals = remote.valueOrNull;
    if (totals == null) return stats;
    return stats.copyWith(
      revenue: totals.revenue,
      profit: totals.profit,
      count: totals.transactions,
      storeWide: true,
    );
  });
});

/// Start/end dates (YYYY-MM-DD) for a range, matching the windows
/// [computeDashboardStats] uses so the local and remote figures describe the
/// same period.
/// The selected period as the dates the server wants, for callers outside this
/// file. The scorecard uses it so a cashier's "Last 7 days" covers exactly the
/// days an owner's "Last 7 days" covers — one definition, not two.
(String, String) scorecardRangeDates(DashboardRange range) => _rangeDates(range);

(String, String) _rangeDates(DashboardRange range) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final start = switch (range) {
    DashboardRange.today => today,
    DashboardRange.week => today.subtract(const Duration(days: 6)),
    DashboardRange.days30 => today.subtract(const Duration(days: 29)),
    DashboardRange.thisMonth => DateTime(now.year, now.month, 1),
    // "All time" — the epoch is the server's own default for no start date.
    DashboardRange.all => DateTime(1970, 1, 1),
  };
  String fmt(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  return (fmt(start), fmt(today));
}

DashboardStats computeDashboardStats(
  List<SaleRow> sales,
  List<Product> products,
  DashboardRange range, {
  DateTime? nowOverride,
  // The shop's low-stock default, for products with no reorder point of their
  // own. A parameter rather than a provider read because this function is
  // pure and tested as such; 0 means unset and core/reorder falls back to 5.
  double storeThreshold = 0,
}) {
  final now = nowOverride ?? DateTime.now();
  final startOfToday = DateTime(now.year, now.month, now.day);

  // Period window [start, now] and the equal-length window before it.
  DateTime? start;
  DateTime? prevStart;
  switch (range) {
    case DashboardRange.today:
      start = startOfToday;
      prevStart = startOfToday.subtract(const Duration(days: 1));
    case DashboardRange.week:
      start = startOfToday.subtract(const Duration(days: 6));
      prevStart = start.subtract(const Duration(days: 7));
    case DashboardRange.days30:
      start = startOfToday.subtract(const Duration(days: 29));
      prevStart = start.subtract(const Duration(days: 30));
    case DashboardRange.thisMonth:
      start = DateTime(now.year, now.month, 1);
      prevStart = start.subtract(now.difference(start));
    case DashboardRange.all:
      start = null;
      prevStart = null;
  }

  // Product lookup for cost fallback on cart lines without a recorded cost.
  final productById = {for (final p in products) p.id: p};

  double revenue = 0;
  double cogs = 0;
  double taxTotal = 0;
  double discountTotal = 0;
  int count = 0;
  double prevRevenue = 0;
  DateTime? earliestSale;
  final productAgg = <String, _ProductBucket>{};
  // Bucket key → totals, filled while iterating; the series is assembled after.
  final buckets = <String, _Bucket>{};

  final hourly = range == DashboardRange.today;

  for (final s in sales) {
    final ts = DateTime.tryParse(s.timestamp)?.toLocal();
    if (ts == null) continue;
    if (earliestSale == null || ts.isBefore(earliestSale)) earliestSale = ts;

    Map<String, dynamic>? payload;
    try {
      final decoded = jsonDecode(s.payloadJson);
      if (decoded is Map) payload = Map<String, dynamic>.from(decoded);
    } catch (_) {}

    // Cancelled sales are excluded: their ledger postings are voided and their
    // stock restored, so the server leaves them out of every total. Counting
    // them here was one reason this dashboard read higher than the web's.
    final fulfillment = payload?['fulfillmentStatus']?.toString();
    if (fulfillment == 'cancelled') continue;

    final tax = _num(payload?['tax']);
    // Revenue, exactly as the server defines it: net of order-level discount,
    // excluding sales tax. `subtotal - discount` is used when the payload has
    // them (it always does for a sale this app recorded, and for one pulled
    // from the server); `total - tax` is the fallback for older rows.
    final subtotal = _num(payload?['subtotal']);
    final discount = _num(payload?['discount']);
    final net = subtotal > 0 ? subtotal - discount : s.total - tax;

    final inPeriod = start == null || !ts.isBefore(start);
    if (!inPeriod) {
      if (prevStart != null && !ts.isBefore(prevStart) && ts.isBefore(start)) {
        prevRevenue += net;
      }
      continue;
    }

    revenue += net;
    taxTotal += tax;
    discountTotal += discount;
    count++;

    final key = hourly ? '${ts.hour}' : _dayKey(ts);
    final bucket = buckets.putIfAbsent(key, () => _Bucket());
    bucket.revenue += net;
    bucket.count++;

    // COGS + top products from the cart payload.
    if (payload?['cart'] is List) {
      for (final raw in payload!['cart'] as List) {
        if (raw is! Map) continue;
        final id = raw['productId']?.toString() ?? '';
        final qty = _num(raw['quantity']);
        final price = _num(raw['price']);
        final lineTotal =
            _num(raw['lineTotal']) > 0 ? _num(raw['lineTotal']) : price * qty;
        // Cost AT THE TIME OF SALE (the server stores it per line as
        // `cost_at_sale` and matches it to the sale's period). The product's
        // current cost is only a fallback for a line that never recorded one —
        // using it whenever it differs would restate past profit every time a
        // supplier changed a price.
        final cost = raw['costPrice'] != null
            ? _num(raw['costPrice'])
            : (productById[id]?.costPrice ?? 0);
        cogs += cost * qty;

        if (id.isEmpty) continue;
        final name = raw['name']?.toString() ?? id;
        final pb =
            productAgg.putIfAbsent(id, () => _ProductBucket(id: id, name: name));
        pb.name = name.isNotEmpty ? name : pb.name;
        pb.qty += qty;
        pb.revenue += lineTotal;
      }
    }
  }

  final series = _buildSeries(
    range: range,
    buckets: buckets,
    startOfToday: startOfToday,
    now: now,
    start: start,
    earliestSale: earliestSale,
  );

  final topProducts = productAgg.values
      .map((b) => ProductSales(
            productId: b.id,
            name: b.name,
            quantitySold: b.qty,
            revenue: b.revenue,
          ))
      .toList()
    ..sort((a, b) => b.revenue.compareTo(a.revenue));

  // Inventory snapshot (unaffected by the period filter).
  int low = 0;
  int out = 0;
  double value = 0;
  for (final p in products) {
    if (!p.isActive) continue;
    if (p.stock <= 0) {
      out++;
    } else if (isLow(
      stock: p.stock,
      reorderPoint: p.reorderPoint,
      storeThreshold: storeThreshold,
    )) {
      low++;
    }
    // Stock at COST, matching the server's `SUM(stock * cost_price)` — the
    // figure behind the balance sheet, the accounting summary and the web
    // inventory total. Falling back to the retail price valued stock at what it
    // might sell for, so this card read higher than the same total on the web.
    value += (p.costPrice ?? 0) * p.stock;
  }

  return DashboardStats(
    range: range,
    revenue: revenue,
    profit: revenue - cogs,
    taxTotal: taxTotal,
    discountTotal: discountTotal,
    count: count,
    previousRevenue: range == DashboardRange.all ? null : prevRevenue,
    series: series,
    topProducts: topProducts.take(5).toList(),
    recentSales: sales.take(10).toList(),
    lowStockCount: low,
    outOfStockCount: out,
    totalProducts: products.where((p) => p.isActive).length,
    totalInventoryValue: value,
  );
}

List<SeriesPoint> _buildSeries({
  required DashboardRange range,
  required Map<String, _Bucket> buckets,
  required DateTime startOfToday,
  required DateTime now,
  required DateTime? start,
  required DateTime? earliestSale,
}) {
  if (range == DashboardRange.today) {
    // Hourly, midnight → current hour.
    final points = <SeriesPoint>[];
    for (int h = 0; h <= now.hour; h++) {
      final b = buckets['$h'];
      points.add(SeriesPoint(
        date: startOfToday.add(Duration(hours: h)),
        revenue: b?.revenue ?? 0,
        count: b?.count ?? 0,
        label: h % 6 == 0 ? _hourLabel(h) : '',
      ));
    }
    // Always label the last point so the axis reads to "now".
    if (points.length > 1 && points.last.label.isEmpty) {
      final last = points.removeLast();
      points.add(SeriesPoint(
        date: last.date,
        revenue: last.revenue,
        count: last.count,
        label: _hourLabel(last.date.hour),
      ));
    }
    return points;
  }

  // Daily series from the window start (for "all time": from the first sale,
  // capped at the last 90 days so the chart stays readable).
  var from = start ??
      (earliestSale == null
          ? startOfToday.subtract(const Duration(days: 6))
          : DateTime(earliestSale.year, earliestSale.month, earliestSale.day));
  final cap = startOfToday.subtract(const Duration(days: 89));
  if (start == null && from.isBefore(cap)) from = cap;

  final days = startOfToday.difference(from).inDays + 1;
  final labelStep = (days / 6).ceil().clamp(1, 31);
  final points = <SeriesPoint>[];
  for (int i = 0; i < days; i++) {
    final day = from.add(Duration(days: i));
    final b = buckets[_dayKey(day)];
    String label = '';
    if (range == DashboardRange.week) {
      label = _weekdayLetter(day);
    } else if (i % labelStep == 0 || i == days - 1) {
      label = '${day.day}/${day.month}';
    }
    points.add(SeriesPoint(
      date: day,
      revenue: b?.revenue ?? 0,
      count: b?.count ?? 0,
      label: label,
    ));
  }
  return points;
}

String _hourLabel(int h) {
  if (h == 0) return '12am';
  if (h < 12) return '${h}am';
  if (h == 12) return '12pm';
  return '${h - 12}pm';
}

String _weekdayLetter(DateTime d) =>
    const ['M', 'T', 'W', 'T', 'F', 'S', 'S'][d.weekday - 1];

class _Bucket {
  double revenue = 0;
  int count = 0;
}

class _ProductBucket {
  _ProductBucket({required this.id, required this.name});
  final String id;
  String name;
  double qty = 0;
  double revenue = 0;
}

String _dayKey(DateTime d) {
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '${d.year}-$m-$day';
}

double _num(dynamic v) {
  if (v == null) return 0;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ?? 0;
}

/// Combine two streams into one — emits whenever either source emits.
Stream<R> _combine2<A, B, R>(
  Stream<A> a,
  Stream<B> b,
  R Function(A a, B b) combiner,
) {
  late A latestA;
  late B latestB;
  bool seenA = false;
  bool seenB = false;
  final controller = StreamController<R>.broadcast();
  void emit() {
    if (seenA && seenB) controller.add(combiner(latestA, latestB));
  }
  final subA = a.listen((v) {
    latestA = v;
    seenA = true;
    emit();
  });
  final subB = b.listen((v) {
    latestB = v;
    seenB = true;
    emit();
  });
  controller.onCancel = () {
    subA.cancel();
    subB.cancel();
  };
  return controller.stream;
}
