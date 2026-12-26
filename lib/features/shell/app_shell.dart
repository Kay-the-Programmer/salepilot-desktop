import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../auth/auth_controller.dart';
import '../../core/branding.dart';
import '../../core/theme.dart';
import '../../data/models/user.dart';
import '../customers/collect_screen.dart';
import '../customers/customers_screen.dart';
import '../pos/pos_data_controller.dart';
import '../settings/till_settings_screen.dart';
import '../../data/models/store_settings.dart';
import '../reports/reports_screen.dart';
import '../help/user_guide_screen.dart';
import '../inventory/inventory_screen.dart';
import '../inventory/stock_take_screen.dart';
import '../pos/pos_screen.dart';
import '../sales/sales_history_screen.dart';
import '../../shared/app_ui.dart';

/// One place in the sidebar.
class ShellPlace {
  const ShellPlace(this.id, this.label, this.icon);

  /// The web launcher's route for the same place: pos, inv, dash, crm.
  final String id;
  final String label;
  final IconData icon;
}

/// The places a [user] sees, in the web's order (GlobalNav `PLACE_ORDER`):
/// Till, Stock, Reports, Customers. Reports is "My figures" for a cashier,
/// as on the web and the phone.
List<ShellPlace> placesFor(AppUser? user) => [
      if (user?.canPerformSales ?? false)
        const ShellPlace('pos', 'Till', Symbols.point_of_sale_rounded),
      if (user?.canViewInventory ?? false)
        const ShellPlace('inv', 'Stock', Symbols.inventory_2_rounded),
      ShellPlace(
        'dash',
        (user?.canReadDashboard ?? false) ? 'Reports' : 'My figures',
        Symbols.monitoring_rounded,
      ),
      if (user?.canPerformSales ?? false)
        const ShellPlace('crm', 'Customers', Symbols.diversity_3_rounded),
    ];

/// The same few places in the same spot on every screen, as on the web: a
/// sidebar down the left, the screen's own tabs across its top.
///
/// Each place keeps its state while another is shown (a sale half rung up
/// is still there after a look at Stock), but only the place on show can
/// take keyboard focus, so a scanner never types into a hidden till.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  String _current = '';

  Widget _screenFor(String id) => switch (id) {
        'pos' => const PosScreen(),
        'inv' => const InventoryScreen(),
        'crm' => const CustomersScreen(),
        _ => const ReportsScreen(),
      };

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authStateProvider).session?.user;
    final places = placesFor(user);
    if (!places.any((p) => p.id == _current)) _current = places.first.id;
    final index = places.indexWhere((p) => p.id == _current);

    return Scaffold(
      body: Row(
        children: [
          // The same colour as the page, so the places read as part of the
          // window and the white cards are what stands forward.
          SizedBox(
            width: shellRailWidth,
            child: Column(
              children: [
                const SizedBox(height: AppTokens.s4),
                const SalePilotLogo.icon(size: 40),
                const SizedBox(height: AppTokens.s4),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final p in places)
                          _RailItem(
                            icon: p.icon,
                            label: p.label,
                            selected: p.id == _current,
                            onTap: () => setState(() => _current = p.id),
                          ),
                      ],
                    ),
                  ),
                ),
                _MoreButton(user: user),
                const SizedBox(height: AppTokens.s3),
              ],
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: index,
              children: [
                for (final p in places)
                  ExcludeFocus(
                    excluding: p.id != _current,
                    child: TickerMode(
                      enabled: p.id == _current,
                      child: _screenFor(p.id),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The width the sidebar takes from the window, whatever screen is showing.
const double shellRailWidth = 88;

/// A place in the sidebar: its icon in a round highlight when it is the one
/// on show, and its name under it.
class _RailItem extends StatelessWidget {
  const _RailItem({required this.icon, required this.label, required this.onTap, this.selected = false});

  final IconData icon;
  final String label;
  final bool selected;

  /// Null when something around it handles the tap, as the More menu does.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        child: SizedBox(
          width: 80,
          height: 64,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: AppTokens.motionFast,
                width: 56,
                height: 32,
                decoration: BoxDecoration(
                  color: selected ? scheme.secondaryContainer : scheme.secondaryContainer.withValues(alpha: 0),
                  borderRadius: BorderRadius.circular(AppTokens.radiusFull),
                ),
                child: Icon(icon, size: 24, color: color, fill: selected ? 1 : 0),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "More": the work that is not one of the four places, named as the web's
/// app switcher names it.
class _MoreButton extends ConsumerWidget {
  const _MoreButton({required this.user});

  final AppUser? user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<String>(
      tooltip: 'More',
      position: PopupMenuPosition.over,
      offset: const Offset(84, 0),
      onSelected: (v) {
        switch (v) {
          case 'history':
            SalesHistoryScreen.show(context);
          case 'stocktake':
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const StockTakeScreen()),
            );
          case 'collect':
            CollectScreen.show(context, ref.read(posDataProvider).settings ?? StoreSettings());
          case 'settings':
            TillSettingsScreen.show(context);
          case 'guide':
            UserGuideScreen.show(context);
          case 'logout':
            ref.read(authStateProvider.notifier).logout();
        }
      },
      itemBuilder: (_) => [
        if (user?.canPerformSales ?? false) ...[
          menuItem('collect', Symbols.payments_rounded, 'Collect'),
          menuItem('history', Symbols.receipt_long_rounded, 'Sales history'),
        ],
        if (user?.canManageInventory ?? false) menuItem('stocktake', Symbols.fact_check_rounded, 'Stock take'),
        menuItem('settings', Symbols.settings_rounded, 'Settings'),
        menuItem('guide', Symbols.menu_book_rounded, 'User guide'),
        const PopupMenuDivider(),
        menuItem('logout', Symbols.logout_rounded, 'Sign out'),
      ],
      child: const _RailItem(icon: Symbols.menu_rounded, label: 'More', onTap: null),
    );
  }
}
