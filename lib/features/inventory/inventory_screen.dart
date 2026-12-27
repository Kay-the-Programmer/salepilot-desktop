import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:printing/printing.dart';

import '../../app_providers.dart';
import '../../core/responsive.dart';
import '../../core/theme.dart';
import '../../data/models/product.dart';
import '../../core/reorder.dart';
import '../../core/stock/product_checks.dart';
import '../../data/models/store_settings.dart';
import '../../shared/currency.dart';
import '../../shared/tap_guard.dart';
import '../auth/auth_controller.dart';
import '../help/user_guide_screen.dart';
import '../pos/pos_data_controller.dart';
import 'checks/needs_look.dart';
import 'checks/stock_sheets.dart';
import 'checks/till_stock_desk.dart';
import 'inventory_controller.dart';
import 'low_stock_pdf.dart';
import 'stock_take_screen.dart';
import 'widgets/product_create_dialog.dart';
import 'widgets/product_edit_dialog.dart';
import 'widgets/product_picker_dialog.dart';
import 'widgets/stock_activity_dialog.dart';
import '../../shared/app_ui.dart';
import '../../shared/toast.dart';

class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});

  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen>
    with TapGuard {
  final _searchCtrl = TextEditingController();
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    ref.read(usageBeaconProvider).opened('inv');
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Pull the catalog and say what happened. The list itself never blanks —
  /// it's driven by the local database, which the pull reconciles in place.
  Future<void> _refreshFromServer() async {
    setState(() => _refreshing = true);
    String message;
    var failed = false;
    try {
      // Push queued changes first so the server's copy is the newer one.
      await ref.read(syncEngineProvider).drain();
      final count = await ref.read(productsRepositoryProvider).pullFromServer();
      message = 'Catalog updated · $count item${count == 1 ? '' : 's'}';
    } catch (e) {
      message = 'Could not reach the server\nShowing the products saved on this computer.';
      failed = true;
    }
    if (!mounted) return;
    setState(() => _refreshing = false);
    Toaster.of(context).show(message, problem: failed);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final filter = ref.watch(inventoryControllerProvider.select((s) => s.filter));
    final products = ref.watch(filteredInventoryProvider);
    final stats = ref.watch(inventoryStatsProvider);
    final pending = ref.watch(pendingStockAdjustmentsProvider);
    final failed = ref.watch(failedStockAdjustmentsProvider).valueOrNull ?? 0;
    final settings = ref.watch(posDataProvider).settings ?? StoreSettings();
    final issues = ref.watch(productIssuesProvider);
    // The last one was just put right: back to the whole list.
    ref.listen(productIssuesProvider, (_, next) {
      if (next.isEmpty && ref.read(inventoryControllerProvider).filter == StockFilter.needsLook) {
        ref.read(inventoryControllerProvider.notifier).setFilter(StockFilter.all);
      }
    });
    // On narrow windows the labelled CTAs would overflow the app bar, so
    // collapse them to icon buttons.
    final compactBar = context.isMedium;
    // Staff hold `inventory:read` only: they can look up stock and prices at
    // the till, but every write here (new product, edit, adjust, receive,
    // stock take) belongs to `inventory:manage` and is not rendered for them.
    final canManage = ref.watch(authStateProvider).session?.user.canManageInventory ?? false;

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        // Inside the sidebar shell there is nowhere to go back to: the
        // sidebar is the way out. Pushed on its own, it keeps its back arrow.
        automaticallyImplyLeading: false,
        leading: Navigator.of(context).canPop()
            ? IconButton(
                icon: const Icon(Symbols.arrow_back_rounded),
                onPressed: () => Navigator.of(context).pop(),
                tooltip: 'Back',
              )
            : null,
        titleSpacing: Navigator.of(context).canPop() ? 0 : AppTokens.s5,
        title: Row(
          children: [
            const Text('Stock'),
            const SizedBox(width: AppTokens.s3),
            // Changes saved here that the server does not have yet. Shown only
            // when there are some.
            if ((pending.valueOrNull ?? 0) > 0)
              Flexible(
                child: StatusChip(
                  '${pending.valueOrNull} to sync',
                  icon: Symbols.cloud_sync_rounded,
                  color: AppTokens.brandWarning,
                ),
              ),
            // Changes the server refused. They are not counted as waiting, so
            // without this they would vanish silently. Tap to retry.
            if (failed > 0)
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(left: AppTokens.s2),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                    onTap: () => _retryFailedSync(context, ref, failed),
                    child: StatusChip(
                      '$failed failed to sync',
                      icon: Symbols.cloud_off_rounded,
                      color: scheme.error,
                    ),
                  ),
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Symbols.history_rounded),
            tooltip: 'Stock activity',
            onPressed: () => StockActivityDialog.show(context),
          ),
          IconButton(
            icon: _refreshing
                ? const BusyDot(size: 18)
                : const Icon(Symbols.refresh_rounded),
            tooltip: 'Refresh from server',
            onPressed: _refreshing ? null : _refreshFromServer,
          ),
          // Secondary actions overflow — keeps the app bar uncluttered as
          // the feature surface grows. Stock take has its own entry here.
          PopupMenuButton<String>(
            icon: const Icon(Symbols.more_vert_rounded),
            tooltip: 'More actions',
            onSelected: (v) {
              if (v == 'stock-take') {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const StockTakeScreen(),
                  ),
                );
              } else if (v == 'low-stock-pdf') {
                _exportLowStockPdf(context);
              } else if (v == 'guide') {
                UserGuideScreen.show(context);
              }
            },
            itemBuilder: (_) => [
              // A stock take rewrites stock levels, so it is `inventory:manage`.
              if (canManage) menuItem('stock-take', Symbols.checklist_rounded, 'Stock takes'),
              menuItem('low-stock-pdf', Symbols.picture_as_pdf_rounded, 'Low-stock report (PDF)'),
              menuItem('guide', Symbols.menu_book_rounded, 'User guide'),
            ],
          ),
          const SizedBox(width: AppTokens.s2),
          // Secondary CTA — receive a shipment. Pairs with "New product".
          // Collapses to an icon button on narrow windows.
          if (canManage && compactBar)
            IconButton(
              icon: const Icon(Symbols.move_to_inbox_rounded),
              tooltip: 'Receive stock',
              onPressed: () => _openReceiveFlow(context),
            )
          else if (canManage)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 0),
              child: OutlinedButton.icon(
                icon: const Icon(Symbols.move_to_inbox_rounded, size: 18),
                label: const Text('Receive stock'),
                onPressed: () => _openReceiveFlow(context),
              ),
            ),
          if (canManage) const SizedBox(width: AppTokens.s2),
          // Primary CTA — also collapses to a filled icon button when narrow.
          if (canManage && compactBar)
            IconButton.filled(
              icon: Icon(Symbols.add_rounded, color: Theme.of(context).colorScheme.onPrimary),
              tooltip: 'New product',
              onPressed: () => ProductCreateDialog.show(context),
            )
          else if (canManage)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 0),
              child: FilledButton.icon(
                icon: const Icon(Symbols.add_rounded, size: 18),
                label: const Text('New product'),
                onPressed: () => ProductCreateDialog.show(context),
              ),
            ),
          const SizedBox(width: AppTokens.s4),
        ],
      ),
      body: Column(
        children: [
          // The three figures double as the way into the list they count.
          Padding(
            padding: const EdgeInsets.fromLTRB(AppTokens.s5, AppTokens.s2, AppTokens.s5, AppTokens.s4),
            child: _StatsRow(
              stats: stats.valueOrNull,
              onPick: ref.read(inventoryControllerProvider.notifier).setFilter,
            ),
          ),
          if (issues.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(AppTokens.s5, 0, AppTokens.s5, AppTokens.s4),
              child: NeedsLook(
                issues: issues,
                showing: filter == StockFilter.needsLook,
                onShow: (on) => ref
                    .read(inventoryControllerProvider.notifier)
                    .setFilter(on ? StockFilter.needsLook : StockFilter.all),
                onFix: () => guard(
                  () => openFixRun(context, ref.read(stockDeskProvider)),
                  tag: 'fix',
                ),
              ),
            ),
          // Stacks on narrow windows so the filter never squeezes the search.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTokens.s5),
            child: Builder(builder: (context) {
              final search = AppSearchField(
                controller: _searchCtrl,
                hint: 'Search by name, SKU, barcode or brand',
                onChanged: ref.read(inventoryControllerProvider.notifier).setQuery,
              );
              final filters = FilterPills<StockFilter>(
                options: const {
                  StockFilter.all: 'All',
                  StockFilter.inStock: 'In stock',
                  StockFilter.lowStock: 'Low',
                  StockFilter.outOfStock: 'Out',
                  StockFilter.archived: 'Archived',
                },
                value: filter,
                onChanged: ref.read(inventoryControllerProvider.notifier).setFilter,
              );
              if (compactBar) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [search, const SizedBox(height: AppTokens.s2), filters],
                );
              }
              return Row(
                children: [Expanded(child: search), const SizedBox(width: AppTokens.s3), filters],
              );
            }),
          ),
          const SizedBox(height: AppTokens.s3),
          Expanded(
            child: products.when(
              data: (list) => list.isEmpty
                  ? _EmptyState(
                      filter: filter,
                      searching: ref.watch(inventoryControllerProvider.select((s) => s.query.trim().isNotEmpty)),
                    )
                  : _ProductList(products: list, settings: settings),
              loading: () =>
                  const Center(child: CircularProgressIndicator()),
              error: (e, _) => EmptyState(
                icon: Symbols.error_rounded,
                title: 'Could not open your stock list',
                message: '$e',
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Builds a low-stock + out-of-stock PDF report and opens the OS-native
  /// print/save dialog via the `printing` package. From there the user can
  /// preview, save as PDF, or send to any installed printer.
  /// Re-arm parked sync entries and push now. Shows the reason the server gave
  /// so a genuine block (no permission, store suspended) isn't retried blindly.
  Future<void> _retryFailedSync(
      BuildContext context, WidgetRef ref, int failed) async {
    final entries = await ref.read(appDatabaseProvider).deadLetterEntries();
    final lastError = entries
        .where((e) => e.endpoint.startsWith('/products'))
        .map((e) => e.lastError)
        .firstWhere((e) => e != null && e.isNotEmpty, orElse: () => null);
    if (!context.mounted) return;
    final retry = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$failed change${failed == 1 ? '' : 's'} not synced'),
        content: Text(
          lastError == null
              ? 'These stock changes are saved on this device but the server '
                  'rejected them. Retry now?'
              : 'These stock changes are saved on this device but the server '
                  'rejected them:\n\n$lastError\n\nRetry now?',
        ),
        actions: [
          TextButton(
            onPressed: () => popOnce(ctx, false),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () => popOnce(ctx, true),
            child: const Text('Retry now'),
          ),
        ],
      ),
    );
    if (retry != true) return;
    await ref.read(syncEngineProvider).retryDeadLetters();
  }

  Future<void> _exportLowStockPdf(BuildContext context) =>
      guard(() => _exportLowStockPdfGuarded(context), tag: 'low-stock-pdf');

  Future<void> _exportLowStockPdfGuarded(BuildContext context) async {
    final settings =
        ref.read(posDataProvider).settings ?? StoreSettings();
    // Read the full active+archived product list once for the report. We
    // bypass the filter so the PDF always shows the canonical "what needs
    // reordering" picture regardless of what filter the user has set.
    final repo = ref.read(productsRepositoryProvider);
    final allProducts = await repo.watchAll().first;
    final doc = await buildLowStockReportPdf(
      allProducts: allProducts,
      settings: settings,
    );
    await Printing.layoutPdf(
      onLayout: (format) async => doc.save(),
      name:
          'low-stock-${DateTime.now().toIso8601String().substring(0, 10)}.pdf',
    );
  }

  /// Page-level "Receive shipment" entry point: picks a product first, then
  /// hands off to the existing receive dialog with that product preselected.
  /// Mirrors the web app's flow, where receiving is initiated from inventory
  /// rather than buried per-row.
  Future<void> _openReceiveFlow(BuildContext context) =>
      guard(() => _openReceiveFlowGuarded(context), tag: 'receive');

  Future<void> _openReceiveFlowGuarded(BuildContext context) async {
    final settings =
        ref.read(posDataProvider).settings ?? StoreSettings();
    final picked = await ProductPickerDialog.show(
      context,
      settings: settings,
      title: 'Receive stock',
      subtitle: 'Pick the product you\'re receiving',
    );
    if (picked == null || !context.mounted) return;
    await openStockSheet(context, ref.read(stockDeskProvider), checkItemOf(picked));
  }

}

/// How much there is, and how much of it needs buying. Stock value at cost and
/// expected sales value are deliberately NOT shown: the desktop app runs on the
/// shop floor, where whoever is standing at the counter can read the screen, and
/// what the store paid for its stock is not their business. Both figures are on
/// the web, which is where an owner looks at them.
class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.stats, required this.onPick});

  /// Null while the first count is still running.
  final InventoryStats? stats;
  final ValueChanged<StockFilter> onPick;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final low = s?.lowStock ?? 0;
    final out = s?.outOfStock ?? 0;
    return ResponsiveCardGrid(
      columnsForWidth: (_) => 3,
      children: [
        StatTile(label: 'Products', value: s == null ? '–' : '${s.total}', onTap: () => onPick(StockFilter.all)),
        StatTile(
          label: 'Low stock',
          value: s == null ? '–' : '$low',
          alert: low > 0 ? AppTokens.brandWarning : null,
          onTap: () => onPick(StockFilter.lowStock),
        ),
        StatTile(
          label: 'Out of stock',
          value: s == null ? '–' : '$out',
          alert: out > 0 ? AppTokens.brandDanger : null,
          onTap: () => onPick(StockFilter.outOfStock),
        ),
      ],
    );
  }
}

// ───────────────────────────────────────────────────────────────────────
// Product list
// ───────────────────────────────────────────────────────────────────────
class _ProductList extends ConsumerWidget {
  const _ProductList({required this.products, required this.settings});
  final List<Product> products;
  final StoreSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Read-only for staff (`inventory:read`): they look up prices and stock at
    // the till, but every mutating row action belongs to `inventory:manage`.
    final canManage =
        ref.watch(authStateProvider).session?.user.canManageInventory ?? false;
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.s5, 0, AppTokens.s5, AppTokens.s5,
      ),
      itemCount: products.length,
      separatorBuilder: (_, _) => const SizedBox.shrink(),
      itemBuilder: (_, i) {
        final p = products[i];
        return Consumer(
          builder: (context, ref, _) => _ProductRow(
            product: p,
            settings: settings,
            canManage: canManage,
            issue: ref.watch(productIssuesProvider.select((all) => all[p.id])),
            onFix: () => openFixRun(context, ref.read(stockDeskProvider), startAt: p.id),
            onAdjust: () => openStockSheet(
              context,
              ref.read(stockDeskProvider),
              checkItemOf(p, storeThreshold: settings.lowStockThreshold.toDouble()),
              direction: StockDirection.count,
            ),
            onEdit: () => ProductEditDialog.show(context, p),
            onReceive: () => openStockSheet(
              context,
              ref.read(stockDeskProvider),
              checkItemOf(p, storeThreshold: settings.lowStockThreshold.toDouble()),
            ),
            onViewHistory: () => StockActivityDialog.show(
              context,
              productId: p.id,
              productName: p.name,
            ),
            onToggleArchive: () async {
              await ref.read(productsRepositoryProvider).setArchived(
                    productId: p.id,
                    archived: p.isActive, // toggle
                  );
              ref.read(syncEngineProvider).drain();
              if (context.mounted) {
                Toaster.of(context).show(p.isActive
                        ? 'Archived "${p.name}"'
                        : 'Restored "${p.name}"');
              }
            },
            onDelete: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Delete this product?'),
                  content: Text(
                    'This permanently removes "${p.name}" from your catalog. '
                    'Past sales referencing it will keep their snapshot, but the '
                    'product won\'t appear in lists or reports again.\n\n'
                    'Consider archiving instead if you may want it back later.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => popOnce(ctx, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTokens.brandDanger,
                      ),
                      onPressed: () => popOnce(ctx, true),
                      child: const Text('Delete'),
                    ),
                  ],
                ),
              );
              if (ok != true) return;
              await ref.read(productsRepositoryProvider).deleteProduct(p.id);
              ref.read(syncEngineProvider).drain();
              if (context.mounted) {
                Toaster.of(context).show('Deleted "${p.name}"');
              }
            },
          ),
        );
      },
    );
  }
}

/// One product. Tapping it corrects the count, the commonest reason to be
/// here; the pencil edits it; everything else is under the three dots. All of
/// it is always on show, because a touch till has no pointer to hover with.
class _ProductRow extends StatelessWidget {
  const _ProductRow({
    required this.product,
    required this.settings,
    required this.canManage,
    required this.issue,
    required this.onFix,
    required this.onAdjust,
    required this.onEdit,
    required this.onReceive,
    required this.onViewHistory,
    required this.onToggleArchive,
    required this.onDelete,
  });

  final Product product;
  final StoreSettings settings;

  /// Holds `inventory:manage`. False hides every write action on the row.
  final bool canManage;

  /// The mistake most worth fixing on it, if there is one.
  final ProductIssue? issue;
  final VoidCallback onFix;
  final VoidCallback onAdjust;
  final VoidCallback onEdit;
  final VoidCallback onReceive;
  final VoidCallback onViewHistory;
  final VoidCallback onToggleArchive;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final p = product;
    final archived = !p.isActive;
    final counted = p.trackStock;
    final out = counted && p.stock <= 0;
    final low = counted &&
        !out &&
        isLow(stock: p.stock, reorderPoint: p.reorderPoint, storeThreshold: settings.lowStockThreshold);

    final Widget status;
    if (archived) {
      status = const StatusChip('Archived');
    } else if (!counted) {
      status = const Text('Made to order');
    } else if (out) {
      status = const StatusChip('Out of stock', color: AppTokens.brandDanger);
    } else {
      final left = '${formatQuantity(p.stock, isWeighed: p.isWeighed)}${p.isWeighed ? ' kg' : ''} left';
      status = low ? StatusChip(left, color: AppTokens.brandWarning) : Text(left);
    }

    return AppRow(
      leading: RowTile(
        icon: counted ? Symbols.inventory_2_rounded : Symbols.restaurant_rounded,
        imageUrl: p.imageUrls.isEmpty ? null : p.imageUrls.first,
      ),
      title: p.name,
      subtitle: Text(issue != null ? '${p.sku} · ${issue!.id.label}' : low ? '${p.sku} · Reorder at ${_plain(thresholdFor(p.reorderPoint, settings.lowStockThreshold))}' : p.sku),
      value: formatCurrency(p.price, settings),
      below: Padding(padding: const EdgeInsets.only(top: 2), child: status),
      onTap: !canManage
          ? onViewHistory
          : archived
              ? onToggleArchive
              : (counted ? onAdjust : onEdit),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!canManage)
            IconButton(
              icon: const Icon(Symbols.history_rounded),
              tooltip: 'View history',
              onPressed: onViewHistory,
            )
          else if (archived)
            IconButton(
              icon: const Icon(Symbols.unarchive_rounded),
              tooltip: 'Restore product',
              onPressed: onToggleArchive,
            )
          else ...[
            if (issue != null)
              Tooltip(
                message: 'Fix: ${issue!.id.label}',
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: StatusChip.readable(
                      issue!.id == IssueId.loss || issue!.id == IssueId.extraZero
                          ? AppTokens.brandDanger
                          : AppTokens.brandWarning,
                      Theme.of(context).brightness,
                    ),
                  ),
                  onPressed: onFix,
                  child: const Text('Fix'),
                ),
              ),
            IconButton(
              icon: const Icon(Symbols.edit_rounded),
              tooltip: 'Edit product',
              onPressed: onEdit,
            ),
            PopupMenuButton<VoidCallback>(
              tooltip: 'More actions',
              icon: const Icon(Symbols.more_vert_rounded),
              onSelected: (run) => run(),
              itemBuilder: (_) => [
                if (counted) ...[
                  menuItem(onAdjust, Symbols.tune_rounded, 'Change stock'),
                  menuItem(onReceive, Symbols.move_to_inbox_rounded, 'Receive stock'),
                ],
                menuItem(onViewHistory, Symbols.history_rounded, 'View history'),
                const PopupMenuDivider(),
                menuItem(onToggleArchive, Symbols.archive_rounded, 'Archive'),
                menuItem(onDelete, Symbols.delete_rounded, 'Delete', color: Theme.of(context).colorScheme.error),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static String _plain(double n) => n == n.roundToDouble() ? n.toInt().toString() : n.toString();
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.filter, required this.searching});

  final StockFilter filter;
  final bool searching;

  @override
  Widget build(BuildContext context) {
    if (searching) {
      return const EmptyState(
        icon: Symbols.search_off_rounded,
        title: 'No products match',
        message: 'Check the spelling, or try another filter.',
      );
    }
    final (icon, title, message) = switch (filter) {
      StockFilter.outOfStock => (
        Symbols.check_circle_rounded,
        'Nothing is out of stock',
        'Everything you count has some left.',
      ),
      StockFilter.lowStock => (
        Symbols.check_circle_rounded,
        'Nothing is running low',
        'Everything is above its reorder point.',
      ),
      StockFilter.inStock => (
        Symbols.inventory_2_rounded,
        'Nothing in stock',
        'Receive stock and it will show here.',
      ),
      StockFilter.archived => (
        Symbols.archive_rounded,
        'No archived products',
        'Products you archive will show here.',
      ),
      StockFilter.needsLook => (
        Symbols.check_circle_rounded,
        'Nothing needs a look',
        'Everything you sell has a sensible price and cost.',
      ),
      StockFilter.all => (
        Symbols.inventory_2_rounded,
        'No products yet',
        'Add your first product to start selling it.',
      ),
    };
    return EmptyState(icon: icon, title: title, message: message);
  }
}
