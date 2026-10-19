import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app_providers.dart';
import '../../core/config.dart';
import '../../core/theme.dart';
import '../../core/url_launcher.dart';
import '../auth/auth_controller.dart';
import 'subscription.dart';

/// Full-screen block shown when the till cannot trade: the subscription (or
/// trial) lapsed past its grace window, or a platform operator suspended the
/// store. Directs the operator to pay via the web billing page — payment is
/// never collected in the desktop app — and lets them re-check once they have.
///
/// It deliberately shows what the shop still HAS (plan, period end, how many
/// offline sales are waiting to sync): a locked till is alarming, and the one
/// thing a shopkeeper needs to hear first is that nothing was lost.
class SubscriptionGate extends ConsumerStatefulWidget {
  const SubscriptionGate({super.key});

  @override
  ConsumerState<SubscriptionGate> createState() => _SubscriptionGateState();
}

class _SubscriptionGateState extends ConsumerState<SubscriptionGate> {
  bool _checking = false;

  Future<void> _recheck() async {
    setState(() => _checking = true);
    await ref.read(authStateProvider.notifier).refreshSubscription();
    if (mounted) setState(() => _checking = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sub = ref.watch(subscriptionProvider);
    final user = ref.watch(authStateProvider).session?.user;
    // Unsynced sales the till is still holding. Shown so the operator can see
    // that locking did not throw away the day's takings.
    final pending = ref.watch(syncStatusProvider).maybeWhen(
          data: (s) => s.pending,
          orElse: () => 0,
        );

    return Scaffold(
      backgroundColor: scheme.surface,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppTokens.s6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Container(
              padding: const EdgeInsets.all(AppTokens.s8),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(AppTokens.radius2xl),
                border: Border.all(color: scheme.outlineVariant),
                boxShadow: AppTokens.shadowMd(),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: scheme.errorContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.lock_outline_rounded, size: 30, color: scheme.onErrorContainer),
                  ),
                  const SizedBox(height: AppTokens.s4),
                  Text(
                    _title(sub.lockKind),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: AppTokens.s2),
                  Text(
                    sub.message,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 14, height: 1.5),
                  ),
                  if (sub.plan != null && sub.plan!.isNotEmpty) ...[
                    const SizedBox(height: AppTokens.s3),
                    _chip(scheme, 'Plan: ${sub.plan}'),
                  ],
                  if (sub.endsAt != null) ...[
                    const SizedBox(height: AppTokens.s2),
                    _chip(scheme, 'Period ended ${_formatDate(sub.endsAt!)}'),
                  ],
                  const SizedBox(height: AppTokens.s4),
                  _reassurance(context, pending),
                  const SizedBox(height: AppTokens.s5),
                  Text(
                    'Pay from the SalePilot website — this till cannot take '
                    'subscription payments. Sign in there with ${user?.email ?? 'your account'}.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12, height: 1.4),
                  ),
                  const SizedBox(height: AppTokens.s3),
                  SizedBox(
                    height: 52,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      label: Text(
                        sub.lockKind == LockKind.subscriptionLapsed
                            ? 'Pay on the web'
                            : 'Manage subscription',
                      ),
                      style: AppTheme.actionButton(scheme),
                      onPressed: () => openExternalUrl(AppConfig.billingUrl),
                    ),
                  ),
                  const SizedBox(height: AppTokens.s2),
                  SizedBox(
                    height: 48,
                    child: OutlinedButton.icon(
                      icon: _checking
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(_checking ? 'Checking…' : "I've renewed — re-check"),
                      onPressed: _checking ? null : _recheck,
                    ),
                  ),
                  const SizedBox(height: AppTokens.s4),
                  TextButton(
                    onPressed: () => ref.read(authStateProvider.notifier).logout(),
                    child: Text('Sign out${user != null ? ' (${user.email})' : ''}'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _title(LockKind kind) {
    switch (kind) {
      case LockKind.subscriptionLapsed:
        return 'This till is locked';
      case LockKind.storeSuspended:
        return 'Store suspended';
      case LockKind.serverRefused:
      case LockKind.none:
        return 'Store unavailable';
    }
  }

  static String _formatDate(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final l = d.toLocal();
    return '${l.day} ${months[l.month - 1]} ${l.year}';
  }

  /// The "nothing is lost" panel. A cashier staring at a locked register needs
  /// this before they need the billing link.
  Widget _reassurance(BuildContext context, int pending) {
    final scheme = Theme.of(context).colorScheme;
    final lines = <String>[
      'Your products, customers and sales history are all still here.',
      if (pending > 0)
        '$pending sale${pending == 1 ? '' : 's'} recorded offline '
            '${pending == 1 ? 'is' : 'are'} saved on this computer and will sync once you renew.'
      else
        'Everything on this till has been saved.',
      'Selling resumes the moment the payment goes through.',
    ];
    return Container(
      padding: const EdgeInsets.all(AppTokens.s4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check_circle_outline_rounded, size: 16, color: scheme.primary),
                  const SizedBox(width: AppTokens.s2),
                  Expanded(
                    child: Text(
                      line,
                      style: TextStyle(fontSize: 12, height: 1.4, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _chip(ColorScheme scheme, String text) {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(AppTokens.radiusXl),
        ),
        child: Text(text, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// Thin persistent banner shown above the app while in the subscription grace
/// window (past due / nearing expiry). Non-dismissible — it's a renewal nudge.
class SubscriptionBanner extends StatelessWidget {
  const SubscriptionBanner({super.key, required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    const amber = AppTokens.brandWarning;
    return Material(
      color: amber.withValues(alpha: 0.14),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTokens.s4, vertical: 8),
          child: Row(
            children: [
              const Icon(Icons.info_outline_rounded, size: 18, color: amber),
              const SizedBox(width: AppTokens.s2),
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: AppTokens.s2),
              TextButton(
                onPressed: () => openExternalUrl(AppConfig.billingUrl),
                style: TextButton.styleFrom(
                  foregroundColor: amber,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Renew'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
