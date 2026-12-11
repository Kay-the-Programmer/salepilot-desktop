/// A person's own figures, as `GET /reports/scorecard` answers them.
///
/// Deliberately identical to the phone app's
/// `features/reports/domain/role_scorecard.dart`: the payload is one contract,
/// and two parsers that drift are two sets of figures a shopkeeper cannot
/// reconcile. If one changes, change both.
///
/// The SERVER decides which cards this role may be shown and which of them the
/// shop owner has switched on. [cards] is that answer, and every getter here
/// returns null for a card the server did not grant. Nothing is filtered on the
/// phone: a card the owner switches off stops arriving, so there is no build of
/// this app — however old, however far from the Play Store — that can still
/// show it.
///
/// No cost, profit or margin field exists on this model at all. That is not an
/// omission to fill in later; it is the point of the endpoint.
class RoleScorecard {
  const RoleScorecard({
    required this.startDate,
    required this.endDate,
    required this.cards,
    this.mySales,
    this.myTransactions,
    this.myBasket,
    this.myTopItems = const [],
    this.myPaymentMix = const [],
    this.myCreditGiven,
    this.myReturns,
    this.myTrend,
    this.storeTakings,
    this.lowStock,
  });

  final String startDate;
  final String endDate;

  /// The card keys the server granted, in catalogue order.
  final List<String> cards;

  final double? mySales;
  final ScorecardCount? myTransactions;
  final double? myBasket;
  final List<ScorecardItem> myTopItems;
  final List<ScorecardPayment> myPaymentMix;
  final ScorecardCredit? myCreditGiven;
  final ScorecardReturns? myReturns;
  final ScorecardTrend? myTrend;
  final ScorecardTakings? storeTakings;
  final ScorecardLowStock? lowStock;

  bool has(String key) => cards.contains(key);

  /// True when the owner has switched everything off for this role. A real
  /// state, and a different screen from "nothing sold yet".
  bool get isEmpty => cards.isEmpty;

  static double _d(Object? v) =>
      v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
  static int _i(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

  factory RoleScorecard.fromJson(Map<String, dynamic> json) {
    final metrics = (json['metrics'] as Map?)?.cast<String, dynamic>() ?? {};
    Map<String, dynamic>? m(String k) =>
        (metrics[k] as Map?)?.cast<String, dynamic>();
    List<Map<String, dynamic>> l(String k) =>
        ((metrics[k] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();

    final mySales = m('mySales');
    final myTx = m('myTransactions');
    final basket = m('myBasket');
    final credit = m('myCreditGiven');
    final returns = m('myReturns');
    final trend = m('myTrend');
    final takings = m('storeTakings');
    final low = m('lowStock');

    return RoleScorecard(
      startDate: '${json['startDate'] ?? ''}',
      endDate: '${json['endDate'] ?? ''}',
      cards: ((json['cards'] as List?) ?? const [])
          .map((e) => '$e')
          .toList(growable: false),
      mySales: mySales == null ? null : _d(mySales['revenue']),
      myTransactions: myTx == null
          ? null
          : ScorecardCount(
              transactions: _i(myTx['transactions']),
              units: _i(myTx['units']),
            ),
      myBasket: basket == null ? null : _d(basket['averageBasket']),
      myTopItems: l('myTopItems')
          .map((e) => ScorecardItem(name: '${e['name']}', units: _i(e['units'])))
          .toList(growable: false),
      myPaymentMix: l('myPaymentMix')
          .map(
            (e) => ScorecardPayment(
              method: '${e['method']}',
              amount: _d(e['amount']),
              count: _i(e['count']),
            ),
          )
          .toList(growable: false),
      myCreditGiven: credit == null
          ? null
          : ScorecardCredit(
              sales: _i(credit['sales']),
              outstanding: _d(credit['outstanding']),
            ),
      myReturns: returns == null
          ? null
          : ScorecardReturns(
              returns: _i(returns['returns']),
              refunded: _d(returns['refunded']),
            ),
      myTrend: trend == null
          ? null
          : ScorecardTrend(
              revenue: _d(trend['revenue']),
              previousRevenue: _d(trend['previousRevenue']),
              transactions: _i(trend['transactions']),
              previousTransactions: _i(trend['previousTransactions']),
            ),
      storeTakings: takings == null
          ? null
          : ScorecardTakings(
              revenue: _d(takings['revenue']),
              transactions: _i(takings['transactions']),
            ),
      lowStock: low == null
          ? null
          : ScorecardLowStock(
              count: _i(low['count']),
              outOfStock: _i(low['outOfStock']),
              items: ((low['items'] as List?) ?? const [])
                  .whereType<Map>()
                  .map(
                    (e) => ScorecardLowItem(
                      name: '${e['name']}',
                      stock: _d(e['stock']),
                      threshold: _d(e['threshold']),
                    ),
                  )
                  .toList(growable: false),
            ),
    );
  }
}

class ScorecardCount {
  const ScorecardCount({required this.transactions, required this.units});
  final int transactions;
  final int units;
}

class ScorecardItem {
  const ScorecardItem({required this.name, required this.units});
  final String name;
  final int units;
}

class ScorecardPayment {
  const ScorecardPayment({
    required this.method,
    required this.amount,
    required this.count,
  });
  final String method;
  final double amount;
  final int count;

  /// `mobile_money` reads as "Mobile Money" on the card.
  String get label => method.isEmpty
      ? 'Other'
      : method
            .replaceAll(RegExp(r'[_-]+'), ' ')
            .split(' ')
            .where((w) => w.isNotEmpty)
            .map((w) => w[0].toUpperCase() + w.substring(1))
            .join(' ');
}

class ScorecardCredit {
  const ScorecardCredit({required this.sales, required this.outstanding});
  final int sales;
  final double outstanding;
}

class ScorecardReturns {
  const ScorecardReturns({required this.returns, required this.refunded});
  final int returns;
  final double refunded;
}

class ScorecardTrend {
  const ScorecardTrend({
    required this.revenue,
    required this.previousRevenue,
    required this.transactions,
    required this.previousTransactions,
  });
  final double revenue;
  final double previousRevenue;
  final int transactions;
  final int previousTransactions;

  /// Null when there is no prior baseline — the card then says "no comparison
  /// yet" rather than claiming a rise of 100% off zero.
  double? get revenuePct => previousRevenue > 0
      ? ((revenue - previousRevenue) / previousRevenue) * 100
      : null;
  bool get up => revenue >= previousRevenue;
}

class ScorecardTakings {
  const ScorecardTakings({required this.revenue, required this.transactions});
  final double revenue;
  final int transactions;
}

class ScorecardLowItem {
  const ScorecardLowItem({
    required this.name,
    required this.stock,
    required this.threshold,
  });
  final String name;
  final double stock;
  final double threshold;
}

class ScorecardLowStock {
  const ScorecardLowStock({
    required this.count,
    required this.outOfStock,
    required this.items,
  });
  final int count;
  final int outOfStock;
  final List<ScorecardLowItem> items;
}
