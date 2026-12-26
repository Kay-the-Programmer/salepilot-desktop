class ReportDashboard {
  const ReportDashboard({
    required this.totalRevenue,
    required this.totalProfit,
    required this.totalExpenses,
    required this.totalTransactions,
    required this.averageOrderValue,
    required this.totalCustomers,
    required this.topProducts,
    required this.recentSales,
    required this.cashInflow,
    required this.cashOutflow,
    required this.grossMargin,
    required this.netMargin,
    this.salesByCategory = const [],
    this.inventoryTotalUnits = 0,
    this.inventoryTotalProducts = 0,
    this.inventoryRetailValue = 0,
  });

  final double totalRevenue;
  final double totalProfit;
  final double totalExpenses;
  final int totalTransactions;
  final double averageOrderValue;
  final int totalCustomers;
  final List<TopProduct> topProducts;
  final List<RecentSaleItem> recentSales;
  final double cashInflow;
  final double cashOutflow;
  final double grossMargin;
  final double netMargin;
  final List<CategorySales> salesByCategory;
  final double inventoryTotalUnits;
  final int inventoryTotalProducts;
  final double inventoryRetailValue;

  double get netCashflow => cashInflow - cashOutflow;
  double get profitMargin =>
      totalRevenue > 0 ? (totalProfit / totalRevenue * 100) : 0;

  factory ReportDashboard.fromJson(Map<String, dynamic> json) {
    // API returns nested: { sales: {...}, inventory: {...}, cashflow: {...}, customers: {...} }
    final sales =
        json['sales'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    final inventory =
        json['inventory'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    final cashflow =
        json['cashflow'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    final customers =
        json['customers'] as Map<String, dynamic>? ?? const <String, dynamic>{};

    return ReportDashboard(
      totalRevenue: _num(sales['totalRevenue']),
      totalProfit: _num(sales['totalProfit'] ?? sales['netIncome']),
      totalExpenses: _num(sales['totalOperatingExpenses']),
      totalTransactions: _int(sales['totalTransactions']),
      averageOrderValue: _num(sales['avgSaleValue']),
      totalCustomers: _int(customers['totalCustomers']),
      grossMargin: _num(sales['grossMargin']),
      netMargin: _num(sales['netMargin']),
      topProducts: (sales['topProductsByRevenue'] as List? ?? [])
          .map((e) => TopProduct.fromJson(e as Map<String, dynamic>))
          .toList(),
      recentSales: (sales['recentOrders'] as List? ?? [])
          .map((e) => RecentSaleItem.fromJson(e as Map<String, dynamic>))
          .toList(),
      salesByCategory: (sales['salesByCategory'] as List? ?? [])
          .map((e) => CategorySales.fromJson(e as Map<String, dynamic>))
          .toList(),
      cashInflow: _num(cashflow['totalInflow']),
      cashOutflow: _num(cashflow['totalOutflow']),
      inventoryTotalUnits: _num(inventory['totalUnits']),
      inventoryTotalProducts: _int(inventory['totalProducts']),
      inventoryRetailValue: _num(inventory['totalRetailValue']),
    );
  }

  static double _num(dynamic v) => (v as num?)?.toDouble() ?? 0;
  static int _int(dynamic v) => (v as num?)?.toInt() ?? 0;
}

class TopProduct {
  const TopProduct({
    required this.name,
    required this.totalSold,
    required this.totalRevenue,
  });

  final String name;
  final double totalSold;
  final double totalRevenue;

  factory TopProduct.fromJson(Map<String, dynamic> json) {
    return TopProduct(
      name: json['name'] as String? ?? '',
      totalSold:
          (json['quantity'] as num?)?.toDouble() ??
          (json['totalSold'] as num?)?.toDouble() ??
          0,
      totalRevenue:
          (json['revenue'] as num?)?.toDouble() ??
          (json['totalRevenue'] as num?)?.toDouble() ??
          0,
    );
  }
}

class RecentSaleItem {
  const RecentSaleItem({
    required this.id,
    required this.total,
    required this.date,
    required this.paymentStatus,
    this.customerName,
    this.channel,
  });

  final String id;
  final double total;
  final String date;
  final String paymentStatus;
  final String? customerName;
  final String? channel;

  factory RecentSaleItem.fromJson(Map<String, dynamic> json) {
    return RecentSaleItem(
      id:
          json['transactionId'] as String? ??
          json['id'] as String? ??
          json['_id'] as String? ??
          '',
      total: (json['total'] as num?)?.toDouble() ?? 0,
      date:
          json['timestamp'] as String? ??
          json['date'] as String? ??
          json['createdAt'] as String? ??
          '',
      paymentStatus: json['paymentStatus'] as String? ?? 'unknown',
      customerName: json['customerName'] as String?,
      channel: json['channel'] as String?,
    );
  }
}

class CategorySales {
  const CategorySales({required this.name, required this.revenue});

  final String name;
  final double revenue;

  factory CategorySales.fromJson(Map<String, dynamic> json) {
    return CategorySales(
      name: json['name'] as String? ?? '',
      revenue: (json['revenue'] as num?)?.toDouble() ?? 0,
    );
  }
}
