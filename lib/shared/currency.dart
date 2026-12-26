import 'package:intl/intl.dart';

import '../data/models/store_settings.dart';

String formatCurrency(double amount, StoreSettings settings) {
  // A shop that writes its currency after the figure: "20.00K", with the minus
  // in front of the whole thing, as the web's formatCurrency does.
  if (settings.currencyPosition == 'after') {
    final figure = NumberFormat('#,##0.00', 'en_US').format(amount.abs());
    return '${amount < 0 ? '-' : ''}$figure${settings.currencySymbol}';
  }
  try {
    final fmt = NumberFormat.currency(
      symbol: settings.currencySymbol,
      decimalDigits: 2,
      name: settings.currencyCode,
    );
    return fmt.format(amount);
  } catch (_) {
    return '${settings.currencySymbol}${amount.toStringAsFixed(2)}';
  }
}

String formatQuantity(double qty, {bool isWeighed = false}) {
  if (!isWeighed && qty == qty.roundToDouble()) {
    return qty.toStringAsFixed(0);
  }
  return qty.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}
