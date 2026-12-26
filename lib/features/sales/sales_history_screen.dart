import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../app_providers.dart';
import '../../core/receipt_escpos.dart' show receiptCode;
import '../../core/receipt_printer.dart';
import '../../core/theme.dart';
import '../../data/models/sale.dart';
import '../../data/models/store_settings.dart';
import '../../data/repositories/sales_repository.dart';
import '../../shared/currency.dart';
import '../pos/pos_data_controller.dart';
import '../pos/widgets/receipt_dialog.dart';
import 'sale_summary.dart';
import '../../shared/app_ui.dart';

/// Sales rung up recently, and a way to hand over the receipt again.
///
/// The till had no history at all: once the receipt dialog was dismissed the
/// sale was gone from view, so "can I have another copy" or "what did I charge
/// them" had no answer at the counter. Both are ordinary counter questions, and
/// both were reasons to go and open the web app instead.
///
/// Reprinting is one tap rather than a screen of its own, because that is the
/// whole reason a cashier comes here.
final salesHistoryProvider = FutureProvider.autoDispose<SalesHistoryResult>((ref) async {
  return ref.watch(salesRepositoryProvider).history();
});

class SalesHistoryScreen extends ConsumerStatefulWidget {
  const SalesHistoryScreen({super.key});

  static Future<void> show(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SalesHistoryScreen()));

  @override
  ConsumerState<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

class _SalesHistoryScreenState extends ConsumerState<SalesHistoryScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  String? _printing;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Match on what a cashier actually has in front of them: the code printed on
  /// the customer's paper, the customer's name, or — for the customer who lost
  /// their receipt — the thing they say they bought.
  List<Sale> _filter(List<Sale> sales) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return sales;
    return sales.where((s) {
      final code = receiptCode(s.transactionId).toLowerCase();
      final name = (s.customerName ?? '').toLowerCase();
      return code.contains(q) ||
          name.contains(q) ||
          s.transactionId.toLowerCase().contains(q) ||
          s.cart.any((i) => i.name.toLowerCase().contains(q));
    }).toList();
  }

  Future<void> _reprint(Sale sale, StoreSettings settings) async {
    // Two clicks used to print the same receipt twice.
    if (_printing != null) return;
    setState(() => _printing = sale.transactionId);
    try {
      await ref
          .read(receiptPrinterProvider)
          .printReceipt(
            sale,
            settings,
            // The cashier who served the customer, not whoever is signed in now.
            attendedBy: sale.attendedBy,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Receipt ${receiptCode(sale.transactionId)} sent to the printer')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e is PrintFailure ? e.message : 'Could not print the receipt'),
          action: SnackBarAction(label: 'Show', onPressed: () => _view(sale, settings)),
        ),
      );
    } finally {
      if (mounted) setState(() => _printing = null);
    }
  }

  void _view(Sale sale, StoreSettings settings) {
    showDialog<void>(
      context: context,
      builder: (_) => ReceiptDialog(sale: sale, settings: settings, attendedBy: sale.attendedBy),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final settings = ref.watch(posDataProvider).settings ?? StoreSettings();
    final historyAsync = ref.watch(salesHistoryProvider);

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        titleSpacing: 0,
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Symbols.arrow_back_rounded),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('Sales history'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Symbols.refresh_rounded),
            onPressed: () => ref.invalidate(salesHistoryProvider),
          ),
          const SizedBox(width: AppTokens.s2),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppTokens.s4),
                child: AppSearchField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _query = v),
                  hint: 'Search by item, customer or receipt number',
                ),
              ),
              Expanded(
                child: historyAsync.when(
                  loading: () => const Center(child: CircularProgressIndicator()),
                  error: (e, _) =>
                      EmptyState(icon: Symbols.error_rounded, title: 'Could not load sales', message: '$e'),
                  data: (result) {
                    final sales = _filter(result.sales);
                    if (result.sales.isEmpty) {
                      return const EmptyState(
                        icon: Symbols.receipt_long_rounded,
                        title: 'No sales yet',
                        message: 'Sales rung up on this till will appear here, ready to reprint.',
                      );
                    }
                    if (sales.isEmpty) {
                      return const EmptyState(
                        icon: Symbols.search_off_rounded,
                        title: 'Nothing matches that',
                        message: 'Try an item they bought, their name, or the receipt number.',
                      );
                    }
                    return Column(
                      children: [
                        // Saying so beats showing a short list as if it were all of
                        // them — a cashier hunting a sale from another counter needs
                        // to know why it is missing.
                        if (!result.fromServer)
                          const Padding(
                            padding: EdgeInsets.only(bottom: AppTokens.s2),
                            child: StatusChip(
                              'Offline. Showing this till’s own sales only.',
                              icon: Symbols.cloud_off_rounded,
                              color: AppTokens.brandWarning,
                            ),
                          ),
                        Expanded(
                          child: ListView.builder(
                            padding: const EdgeInsets.fromLTRB(AppTokens.s3, 0, AppTokens.s3, AppTokens.s5),
                            itemCount: sales.length,
                            itemBuilder: (context, i) {
                              final sale = sales[i];
                              // A day heading where the day changes, so the rows
                              // themselves only carry a clock time. Scanning "what
                              // did we sell this morning" is then one glance rather
                              // than reading a date off every line.
                              final previous = i == 0 ? null : sales[i - 1];
                              final showHeader = previous == null || !_sameDay(previous.timestamp, sale.timestamp);
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (showHeader) _DayHeader(timestamp: sale.timestamp),
                                  _SaleTile(
                                    sale: sale,
                                    settings: settings,
                                    printing: _printing == sale.transactionId,
                                    onPrint: () => _reprint(sale, settings),
                                    onView: () => _view(sale, settings),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SaleTile extends StatelessWidget {
  const _SaleTile({
    required this.sale,
    required this.settings,
    required this.printing,
    required this.onPrint,
    required this.onView,
  });

  final Sale sale;
  final StoreSettings settings;
  final bool printing;
  final VoidCallback onPrint;
  final VoidCallback onView;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final when = DateTime.tryParse(sale.timestamp)?.toLocal();
    final unpaid = sale.paymentStatus != 'paid';
    final items = saleItemsSummary(sale);
    final code = receiptCode(sale.transactionId);

    return AppRow(
      onTap: onView,
      // What was in the bag, which is how a customer without their receipt
      // describes the sale. Falls back to the code for a sale that has no cart
      // to show: better a bare identifier than a blank line.
      title: items.isNotEmpty ? items : code,
      subtitle: Text(
        [
          if (when != null) _formatTime(when),
          // Kept, and second: this is what matches the paper a customer hands
          // over. Demoted from the title because it identifies a sale without
          // describing one.
          if (items.isNotEmpty) code,
          if ((sale.customerName ?? '').isNotEmpty) sale.customerName!,
        ].join('  ·  '),
      ),
      value: formatCurrency(sale.total, settings),
      below: unpaid
          ? StatusChip(sale.paymentStatus == 'partially_paid' ? 'Part paid' : 'Unpaid', color: scheme.error)
          : null,
      // The reason this screen exists, so it is a button on every row rather
      // than something to go looking for.
      trailing: IconButton(
        tooltip: 'Print receipt again',
        icon: printing ? const BusyDot(size: 18) : const Icon(Symbols.print_rounded),
        onPressed: printing ? null : onPrint,
      ),
    );
  }

  /// Just the clock. The day is carried by the heading above the group, so
  /// repeating it on every row would be noise.
  static String _formatTime(DateTime dt) =>
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
}

/// Which day a run of sales belongs to.
class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.timestamp});

  final String timestamp;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, AppTokens.s4, 12, AppTokens.s1),
      child: SectionLabel(formatSaleDay(timestamp)),
    );
  }
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// A day as a cashier would say it. Today and yesterday cover almost every
/// reprint; anything older is named rather than numbered so it reads at a
/// glance.
String formatSaleDay(String timestamp, {DateTime? now}) {
  final dt = DateTime.tryParse(timestamp)?.toLocal();
  if (dt == null) return 'Earlier';
  final today = now ?? DateTime.now();
  bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  if (sameDay(dt, today)) return 'Today';
  if (sameDay(dt, today.subtract(const Duration(days: 1)))) return 'Yesterday';
  return '${_weekdays[dt.weekday - 1]} ${dt.day} ${_months[dt.month - 1]} ${dt.year}';
}

/// Whether two sale timestamps fall on the same local day.
bool _sameDay(String a, String b) {
  final x = DateTime.tryParse(a)?.toLocal();
  final y = DateTime.tryParse(b)?.toLocal();
  if (x == null || y == null) return false;
  return x.year == y.year && x.month == y.month && x.day == y.day;
}
