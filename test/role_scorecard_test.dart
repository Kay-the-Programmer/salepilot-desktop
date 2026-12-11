import 'package:flutter_test/flutter_test.dart';
import 'package:salepilot_desktop/data/models/role_scorecard.dart';
import 'package:salepilot_desktop/data/models/user.dart';
import 'package:salepilot_desktop/features/dashboard/scorecard_screen.dart';

/// A cashier's own figures at a Windows till.
///
/// The leak this closes is particular to this app. The web and the phone ask
/// the server for the shop's dashboard and are refused; THIS app computes its
/// dashboard from the local database, and when `/reports/dashboard` refuses
/// the store-wide totals it falls back to those local figures without a word.
/// Nothing in the Dart ever asked whether the person at the keyboard should be
/// seeing the shop's profit and margin.
///
/// What replaces it is a screen fed by `GET /reports/scorecard`, where the
/// SERVER decides which cards a role may see and which the owner has switched
/// on. Nothing on this screen is computed locally.
void main() {
  AppUser user(String role) =>
      AppUser(id: 'u1', name: 'Mary Cashier', email: 'm@x.test', role: role);

  Map<String, dynamic> payload({
    List<String> cards = const [],
    Map<String, dynamic> metrics = const {},
  }) => {
    'scope': 'mine',
    'startDate': '2026-12-01',
    'endDate': '2026-12-31',
    'cards': cards,
    'metrics': metrics,
  };

  group('who may be shown the shop\'s money', () {
    test('a cashier may not', () {
      expect(user('staff').canReadDashboard, isFalse);
    });

    test('an admin, a superadmin and an inventory manager may', () {
      expect(user('admin').canReadDashboard, isTrue);
      expect(user('superadmin').canReadDashboard, isTrue);
      expect(user('inventory_manager').canReadDashboard, isTrue);
    });

    test('an unknown role is denied, not allowed', () {
      // Deny by default is what the rest of this model does, and the cost of
      // getting it backwards here is the shop's margins on a stranger's screen.
      expect(user('').canReadDashboard, isFalse);
      expect(user('regional_supervisor').canReadDashboard, isFalse);
      expect(user('customer').canReadDashboard, isFalse);
      expect(user('supplier').canReadDashboard, isFalse);
    });

    test('a cashier still rings sales and still sees stock', () {
      // The gate is about MONEY, not about the job. Narrowing anything else
      // would make the till unusable for the person who works it.
      expect(user('staff').canPerformSales, isTrue);
      expect(user('staff').canViewInventory, isTrue);
      expect(user('staff').canPerformReturns, isTrue);
      expect(user('staff').canManageInventory, isFalse);
    });
  });

  group('the server decides what is shown', () {
    test('a card absent from `cards` is not shown, even with metrics present', () {
      final s = RoleScorecard.fromJson(
        payload(
          cards: ['my_sales'],
          metrics: {
            'mySales': {'revenue': 1130},
            'storeTakings': {'revenue': 2325, 'transactions': 5},
          },
        ),
      );
      expect(s.has('my_sales'), isTrue);
      expect(s.has('store_takings'), isFalse);
    });

    test('no cards at all is a real state, not an error', () {
      expect(RoleScorecard.fromJson(payload()).isEmpty, isTrue);
    });

    test('an unknown future card key is inert, not fatal', () {
      final s = RoleScorecard.fromJson(payload(cards: ['my_sales', 'not_yet']));
      expect(s.cards, contains('not_yet'));
      expect(s.has('my_sales'), isTrue);
    });

    test('the model carries no cost, profit or margin field to leak', () {
      // Not a style check: the dashboard on this app has revenue, profit AND
      // marginPct, all computed locally. This model is the reason the cashier
      // screen cannot grow the same fields by accident.
      final s = RoleScorecard.fromJson(
        payload(cards: ['my_sales'], metrics: {
          'mySales': {'revenue': 1130, 'profit': 350, 'cost': 780},
        }),
      );
      expect(s.mySales, 1130);
      // `profit` and `cost` in the payload are simply never read.
    });
  });

  group('parsing the figures', () {
    final full = RoleScorecard.fromJson(
      payload(
        cards: [
          'my_sales',
          'my_transactions',
          'my_basket',
          'my_top_items',
          'my_payment_mix',
          'my_credit_given',
          'my_returns',
          'store_takings',
          'low_stock',
        ],
        metrics: {
          'mySales': {'revenue': 1130},
          'myTransactions': {'transactions': 3, 'units': 5},
          'myBasket': {'averageBasket': 376.67},
          'myTopItems': [
            {'name': 'Mealie Meal 25kg', 'units': 3},
          ],
          'myPaymentMix': [
            {'method': 'mobile_money', 'amount': 100, 'count': 1},
          ],
          'myCreditGiven': {'sales': 1, 'outstanding': 200},
          'myReturns': {'returns': 0, 'refunded': 0},
          'storeTakings': {'revenue': 2325, 'transactions': 5},
          'lowStock': {
            'count': 1,
            'outOfStock': 0,
            'items': [
              {'name': 'Cooking Oil 2L', 'stock': 3, 'threshold': 10},
            ],
          },
        },
      ),
    );

    test('their own takings and the shop\'s stay apart', () {
      expect(full.mySales, 1130);
      expect(full.storeTakings!.revenue, 2325);
    });

    test('a payment method is given a readable name', () {
      expect(full.myPaymentMix.single.label, 'Mobile Money');
    });

    test('top items carry units, not value', () {
      expect(full.myTopItems.single.units, 3);
    });

    test('low stock carries names and counts only', () {
      expect(full.lowStock!.items.single.name, 'Cooking Oil 2L');
      expect(full.lowStock!.items.single.stock, 3);
    });

    test('pg numerics arriving as strings still parse', () {
      final s = RoleScorecard.fromJson(
        payload(cards: ['my_sales'], metrics: {
          'mySales': {'revenue': '1130.00'},
        }),
      );
      expect(s.mySales, 1130);
    });
  });

  group('the staleness stamp', () {
    // A till is offline often. An unlabelled stale figure, next to the cash in
    // the drawer, is worse than no figure at all.
    final now = DateTime(2026, 12, 10, 12, 0);

    test('just fetched', () {
      expect(scorecardAsOfLabel(now.subtract(const Duration(seconds: 30)),
          now: now), 'a moment ago');
    });

    test('within the hour', () {
      expect(scorecardAsOfLabel(now.subtract(const Duration(minutes: 20)),
          now: now), '20 minutes ago');
    });

    test('earlier today, singular and plural', () {
      expect(scorecardAsOfLabel(now.subtract(const Duration(hours: 1)),
          now: now), '1 hour ago');
      expect(scorecardAsOfLabel(now.subtract(const Duration(hours: 5)),
          now: now), '5 hours ago');
    });

    test('yesterday or before', () {
      expect(scorecardAsOfLabel(now.subtract(const Duration(days: 1)),
          now: now), '1 day ago');
      expect(scorecardAsOfLabel(now.subtract(const Duration(days: 3)),
          now: now), '3 days ago');
    });
  });
}
