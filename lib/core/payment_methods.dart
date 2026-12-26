/// Which money account a payment method lands in: the app's copy of the
/// server's rule (`s-back/src/services/payment-methods.ts`) and the web's
/// (`salepilot/utils/paymentMethods.ts`).
///
/// Kept identical in the phone app and the Windows till. When each guessed for
/// itself, "Mobile Cash" was cash in the drawer and mobile money in the books.
library;

enum MoneyKind { cash, mobileMoney, bank }

final _mobile = RegExp('mtn|airtel|zamtel|mobile|momo|lenco|wallet');
final _cash = RegExp('cash|notes|coins');

/// Mobile money is asked first, so "Mobile Cash" is mobile money. A name the
/// rule does not know is the bank, never the drawer. No name at all is cash.
MoneyKind moneyKindFor(String? method) {
  final name = (method ?? '').trim().toLowerCase();
  if (name.isEmpty) return MoneyKind.cash;
  if (_mobile.hasMatch(name)) return MoneyKind.mobileMoney;
  if (_cash.hasMatch(name)) return MoneyKind.cash;
  return MoneyKind.bank;
}

/// Reference for mobile money the shop collected on its own till.
///
/// A typed operator ID is kept as it is, except that `ref-` is reserved for
/// gateway references the server checks again. With nothing typed, a `MANUAL-`
/// stamp marks the sale as still to be matched to the operator's statement.
String manualMobileMoneyReference(String? typedId) {
  final typed = (typedId ?? '').trim();
  if (typed.isNotEmpty && !typed.toLowerCase().startsWith('ref-')) return typed;
  return 'MANUAL-${typed.isEmpty ? DateTime.now().millisecondsSinceEpoch : typed}';
}
