/// An account the recording form can offer: either an expense category to
/// charge, or a cash/bank account to pay from. Served by GET /expenses/accounts,
/// which is readable by anyone who may record an expense (staff included) —
/// recording doesn't require access to the chart of accounts.
class ExpenseAccount {
  const ExpenseAccount({
    required this.id,
    required this.name,
    this.number,
    this.subType,
  });

  final String id;
  final String name;
  final String? number;

  /// 'cash', 'bank', or 'accounts_payable' when it is to be paid later.
  final String? subType;

  factory ExpenseAccount.fromJson(Map<String, dynamic> json) => ExpenseAccount(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        number: json['number']?.toString(),
        subType: json['subType']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (number != null) 'number': number,
        if (subType != null) 'subType': subType,
      };

  /// "6100 · Transport" when the account is numbered, else just the name.
  String get label => number == null || number!.isEmpty ? name : '$number · $name';
}

/// The two lists the recording form needs.
class ExpenseAccounts {
  const ExpenseAccounts({this.expenseAccounts = const [], this.paymentAccounts = const []});

  /// What the money was spent on (rent, transport, airtime…).
  final List<ExpenseAccount> expenseAccounts;

  /// Where the money came from (petty cash, bank, mobile money…).
  final List<ExpenseAccount> paymentAccounts;

  bool get isEmpty => expenseAccounts.isEmpty || paymentAccounts.isEmpty;

  factory ExpenseAccounts.fromJson(Map<String, dynamic> json) {
    List<ExpenseAccount> parse(String key) {
      final raw = json[key];
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((e) => ExpenseAccount.fromJson(Map<String, dynamic>.from(e)))
          .where((a) => a.id.isNotEmpty)
          .toList();
    }

    return ExpenseAccounts(
      expenseAccounts: parse('expenseAccounts'),
      paymentAccounts: parse('paymentAccounts'),
    );
  }

  Map<String, dynamic> toJson() => {
        'expenseAccounts': expenseAccounts.map((a) => a.toJson()).toList(),
        'paymentAccounts': paymentAccounts.map((a) => a.toJson()).toList(),
      };
}
