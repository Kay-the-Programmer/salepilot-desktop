import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/trading_day.dart';
import '../api/api_client.dart';
import '../db/app_database.dart';
import '../models/expense.dart';

const _uuid = Uuid();

/// settings_kv key holding the cached account options, so the recording form
/// still works on a till that has been offline since it last synced.
const _kAccountsKey = 'expense_accounts_json';

/// Recording an expense from the till.
///
/// Offline-first like everything else here: the expense is written to local
/// SQLite and queued, so a cashier can log petty cash with no network and the
/// POST lands when there is one. The queue treats `/expenses` as a money
/// movement, so a queued expense is never parked — see SalesRepository.
class ExpensesRepository {
  ExpensesRepository({required this.api, required this.db});
  final ApiClient api;
  final AppDatabase db;

  Stream<List<ExpenseRow>> watchRecent({int limit = 50}) =>
      db.watchExpenses(limit: limit);

  /// Total recorded on this device since the shop's day began.
  Future<double> recordedToday({int dayStartHour = 0}) {
    final opened = tradingDayStart(tradingDayOf(DateTime.now(), dayStartHour), dayStartHour);
    return db.expenseTotalSince(opened.millisecondsSinceEpoch);
  }

  /// The accounts the form offers. Refreshed from the server when reachable,
  /// otherwise the last-known set — an offline till can still record.
  Future<ExpenseAccounts> loadAccounts({bool refresh = true}) async {
    if (refresh) {
      try {
        final res = await api.get('/expenses/accounts');
        if (res is Map) {
          final accounts = ExpenseAccounts.fromJson(Map<String, dynamic>.from(res));
          if (!accounts.isEmpty) {
            await db.setSetting(_kAccountsKey, jsonEncode(accounts.toJson()));
            return accounts;
          }
        }
      } on ApiException {
        // Offline, or the role can't read them — fall through to the cache.
      }
    }
    final cached = await db.getSetting(_kAccountsKey);
    if (cached == null) return const ExpenseAccounts();
    try {
      return ExpenseAccounts.fromJson(
          Map<String, dynamic>.from(jsonDecode(cached) as Map));
    } catch (_) {
      return const ExpenseAccounts();
    }
  }

  /// Record an expense: local row first, then queue the server call.
  ///
  /// The client-generated id doubles as the idempotency key, so a retry after a
  /// lost response is deduped server-side instead of recording the spend twice.
  Future<String> recordExpense({
    required String description,
    required double amount,
    required ExpenseAccount expenseAccount,
    required ExpenseAccount paymentAccount,
    DateTime? date,
    String? category,
    String? reference,
    /// The store's own tender (CASH / AIRTEL / MTN …), from Settings.
    String? paymentMethod,
    /// A manager's approval, for one over the shop's pay-out limit.
    String? overrideId,
  }) async {
    final id = 'exp-local-${_uuid.v4()}';
    final on = date ?? DateTime.now();
    final isoDate =
        '${on.year.toString().padLeft(4, '0')}-${on.month.toString().padLeft(2, '0')}-${on.day.toString().padLeft(2, '0')}';

    final body = <String, dynamic>{
      'date': isoDate,
      'description': description,
      'amount': amount,
      'expenseAccountId': expenseAccount.id,
      'expenseAccountName': expenseAccount.name,
      'paymentAccountId': paymentAccount.id,
      'paymentAccountName': paymentAccount.name,
      if (paymentMethod != null && paymentMethod.isNotEmpty) 'paymentMethod': paymentMethod,
      if (category != null && category.isNotEmpty) 'category': category,
      if (reference != null && reference.isNotEmpty) 'reference': reference,
      'overrideId': ?overrideId,
    };

    await db.transaction(() async {
      await db.insertExpense(ExpensesCompanion.insert(
        id: id,
        date: isoDate,
        description: description,
        amount: amount,
        expenseAccountId: expenseAccount.id,
        expenseAccountName: expenseAccount.name,
        paymentAccountId: paymentAccount.id,
        paymentAccountName: paymentAccount.name,
        category: Value(category),
        reference: Value(reference),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ));
      await db.enqueueSync(SyncQueueCompanion.insert(
        endpoint: '/expenses',
        bodyJson: jsonEncode(body),
        refKey: Value('expense:$id'),
        idempotencyKey: Value(id),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ));
    });

    return id;
  }
}
