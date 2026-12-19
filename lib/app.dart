import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_providers.dart';
import 'core/config.dart';
import 'core/theme.dart';
import 'features/auth/auth_controller.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/store_setup_screen.dart';
import 'features/inventory/inventory_screen.dart';
import 'features/pos/pos_screen.dart';
import 'features/subscription/subscription.dart';
import 'features/subscription/subscription_gate.dart';

class SalePilotApp extends ConsumerStatefulWidget {
  const SalePilotApp({super.key});

  @override
  ConsumerState<SalePilotApp> createState() => _SalePilotAppState();
}

class _SalePilotAppState extends ConsumerState<SalePilotApp> {
  late final Future<void> _restored;

  @override
  void initState() {
    super.initState();
    _restored = ref.read(authStateProvider.notifier).restore();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authStateProvider);
    return MaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      home: FutureBuilder<void>(
        future: _restored,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Scaffold(body: Center(child: CircularProgressIndicator()));
          }
          if (!auth.isAuthed) return const LoginScreen();
          if (auth.session!.user.needsStoreSetup) return const StoreSetupScreen();

          // SalePilot is a paid product: once a subscription lapses past its
          // grace window the backend refuses every store route, so the till
          // locks rather than offer a register whose every action fails. An
          // operator suspension and a live server refusal lock it too. Before
          // that point the shop keeps trading behind a warning banner.
          final sub = ref.watch(subscriptionProvider);
          if (sub.storeHardBlocked) {
            return const SubscriptionGate();
          }
          // Land on the surface the signed-in role actually works in: the till
          // for sales roles, the stockroom for an inventory manager. Anyone
          // with neither gets told plainly rather than being dropped into a
          // register they cannot use.
          final user = auth.session?.user;
          final Widget home;
          if (user != null && user.canPerformSales) {
            // Start the ZRA bridge here rather than on the till screen: on the
            // computer that has the VSDC, a sale made at another terminal still
            // has to be filed from this one, whatever screen this one happens
            // to be sitting on. Behind `canPerformSales` because that is the
            // permission the queue routes carry — an inventory-only account
            // would poll and be refused every thirty seconds.
            ref.watch(zraBridgeProvider);
            home = const PosScreen();
          } else if (user != null && user.canViewInventory) {
            home = const InventoryScreen(isHome: true);
          } else {
            home = const _NoDesktopAccess();
          }

          if (sub.shouldWarn) {
            return Column(
              children: [
                SubscriptionBanner(message: sub.message),
                Expanded(child: home),
              ],
            );
          }
          return home;
        },
      ),
    );
  }
}

/// Shown when the signed-in account holds no shop-floor role. The desktop app
/// is the till and the stockroom; owners, customers and suppliers do their work
/// in the web app, so this says so instead of leaving a blank register.
class _NoDesktopAccess extends ConsumerWidget {
  const _NoDesktopAccess();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final user = ref.watch(authStateProvider).session?.user;
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(AppTokens.s6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.desktop_access_disabled_outlined, size: 56, color: scheme.onSurfaceVariant),
                const SizedBox(height: AppTokens.s4),
                Text(
                  'Nothing to do here yet',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: AppTokens.s2),
                Text(
                  'This app runs the till and the stockroom. Your account '
                  '(${user?.role ?? 'unknown role'}) works in the SalePilot web app instead.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant, height: 1.5),
                ),
                const SizedBox(height: AppTokens.s5),
                OutlinedButton.icon(
                  onPressed: () => ref.read(authStateProvider.notifier).logout(),
                  icon: const Icon(Icons.logout),
                  label: const Text('Sign out'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
