import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_prefs.dart';
import '../../core/branding.dart';
import '../../core/config.dart';
import '../../core/theme.dart';
import '../../shared/tap_guard.dart';
import 'auth_controller.dart';
import 'forgot_password_dialog.dart';
import 'register_screen.dart';
import '../../shared/app_ui.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    await ref.read(authStateProvider.notifier).login(
          _emailCtrl.text.trim(),
          _passwordCtrl.text,
        );
    if (!mounted) return;
    final unverified = ref.read(authStateProvider).unverifiedEmail;
    if (unverified == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RegisterScreen(
          verifyEmail: unverified,
          verifyPassword: _passwordCtrl.text,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authStateProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 920;
          return Row(
            children: [
              if (wide)
                Expanded(
                  flex: 5,
                  child: _BrandPanel(),
                ),
              Expanded(
                flex: wide ? 4 : 1,
                child: Container(
                  color: scheme.surface,
                  alignment: Alignment.center,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(AppTokens.s8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 380),
                      child: _LoginForm(
                        formKey: _formKey,
                        emailCtrl: _emailCtrl,
                        passwordCtrl: _passwordCtrl,
                        obscure: _obscure,
                        loading: auth.loading,
                        error: auth.error,
                        onSubmit: _submit,
                        onToggleObscure: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Beside the form on a wide window: who this is and what it does, on the
/// brand's navy, with nothing moving or glowing.
class _BrandPanel extends StatelessWidget {
  static const _points = [
    (Symbols.barcode_scanner_rounded, 'Scan or tap, then charge'),
    (Symbols.cloud_off_rounded, 'Keeps selling without the internet'),
    (Symbols.receipt_long_rounded, 'Prints receipts and opens the drawer'),
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      color: AppTokens.brandPrimary,
      padding: const EdgeInsets.all(AppTokens.s10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SalePilotLogo.icon(size: 44),
              const SizedBox(width: 12),
              Text('SalePilot', style: text.titleLarge?.copyWith(color: Colors.white)),
            ],
          ),
          const Spacer(),
          Text(
            'Sell faster.\nEven offline.',
            style: text.displayMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w600, height: 1.15),
          ),
          const SizedBox(height: AppTokens.s8),
          for (final (icon, label) in _points)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Icon(icon, color: Colors.white.withValues(alpha: 0.85), size: 24),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(label, style: text.bodyLarge?.copyWith(color: Colors.white.withValues(alpha: 0.9))),
                  ),
                ],
              ),
            ),
          const Spacer(flex: 2),
        ],
      ),
    );
  }
}

class _LoginForm extends ConsumerWidget {
  const _LoginForm({
    required this.formKey,
    required this.emailCtrl,
    required this.passwordCtrl,
    required this.obscure,
    required this.loading,
    required this.error,
    required this.onSubmit,
    required this.onToggleObscure,
  });

  final GlobalKey<FormState> formKey;
  final TextEditingController emailCtrl;
  final TextEditingController passwordCtrl;
  final bool obscure;
  final bool loading;
  final String? error;
  final VoidCallback onSubmit;
  final VoidCallback onToggleObscure;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final apiBase = ref.watch(apiBaseUrlProvider);

    return Form(
      key: formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Mobile-only branding (when brand panel is hidden)
          LayoutBuilder(builder: (ctx, c) {
            if (MediaQuery.of(context).size.width >= 920) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(bottom: AppTokens.s6),
              child: Row(
                children: [
                  const SalePilotLogo.icon(size: 40),
                  const SizedBox(width: 10),
                  Text(
                    AppConfig.appName,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            );
          }),
          Text(
            'Welcome back',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: AppTokens.s2),
          Text(
            'Sign in to your store to start ringing up sales.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: AppTokens.s8),
          TextFormField(
            controller: emailCtrl,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email, AutofillHints.username],
            decoration: const InputDecoration(
              labelText: 'Email',
              prefixIcon: Icon(Symbols.mail_rounded),
            ),
            validator: (v) {
              if (v == null || v.trim().isEmpty) return 'Email is required';
              if (!v.contains('@')) return 'Enter a valid email';
              return null;
            },
          ),
          const SizedBox(height: AppTokens.s3),
          TextFormField(
            controller: passwordCtrl,
            obscureText: obscure,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(
              labelText: 'Password',
              prefixIcon: const Icon(Symbols.lock_rounded),
              suffixIcon: IconButton(
                icon: Icon(obscure ? Symbols.visibility_rounded : Symbols.visibility_off_rounded),
                tooltip: obscure ? 'Show password' : 'Hide password',
                onPressed: onToggleObscure,
              ),
            ),
            validator: (v) => (v == null || v.isEmpty) ? 'Password is required' : null,
            onFieldSubmitted: (_) => onSubmit(),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: loading
                  ? null
                  : () => showDialog<void>(
                        context: context,
                        builder: (_) => ForgotPasswordDialog(email: emailCtrl.text.trim()),
                      ),
              child: const Text('Forgot password?'),
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: AppTokens.s4),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: Container(
                key: ValueKey(error),
                padding: const EdgeInsets.all(AppTokens.s3),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                ),
                child: Row(
                  children: [
                    Icon(Symbols.error_rounded, color: scheme.onErrorContainer, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        error!,
                        style: TextStyle(color: scheme.onErrorContainer, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: AppTokens.s6),
          SizedBox(
            height: 52,
            child: FilledButton(
              onPressed: loading ? null : onSubmit,
              child: loading
                  ? const BusyDot(size: 20)
                  : const Text('Sign in'),
            ),
          ),
          const SizedBox(height: AppTokens.s4),
          _orDivider(scheme),
          const SizedBox(height: AppTokens.s4),
          SizedBox(
            height: 52,
            child: OutlinedButton.icon(
              onPressed: loading ? null : () => ref.read(authStateProvider.notifier).loginWithGoogle(),
              icon: Image.asset(
                'assets/google_g_logo.png',
                width: 18,
                height: 18,
                errorBuilder: (_, _, _) => const Icon(Symbols.login_rounded, size: 18),
              ),
              label: const Text('Continue with Google'),
              style: OutlinedButton.styleFrom(
                foregroundColor: scheme.onSurface,
              ),
            ),
          ),
          const SizedBox(height: AppTokens.s3),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'New to SalePilot?',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
              TextButton(
                onPressed: loading
                    ? null
                    : () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const RegisterScreen()),
                        ),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Create account'),
              ),
            ],
          ),
          // Server switcher is a developer affordance — production builds talk
          // to the configured API only, so don't surface (or allow changing)
          // the URL there.
          if (!kReleaseMode) ...[
            const SizedBox(height: AppTokens.s5),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: AppTokens.s3, vertical: AppTokens.s2),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Row(
                children: [
                  Icon(Symbols.dns_rounded, size: 14, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      apiBase,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: () => _showServerDialog(context, ref),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('Change', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _orDivider(ColorScheme scheme) {
    final line = Expanded(child: Divider(color: scheme.outlineVariant));
    return Row(
      children: [
        line,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTokens.s3),
          child: Text(
            'or',
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
        line,
      ],
    );
  }

  Future<void> _showServerDialog(BuildContext context, WidgetRef ref) async {
    final ctrl = TextEditingController(text: ref.read(apiBaseUrlProvider));
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('API server URL'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            hintText: 'http://localhost:5000/api',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => popOnce(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => popOnce(ctx, ctrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (result != null && result.isNotEmpty) {
      final normalized = AppPrefs.normalizeApiBaseUrl(result);
      ref.read(apiBaseUrlProvider.notifier).state = normalized;
      // Persist so the chosen server survives an app restart.
      await ref.read(appPrefsProvider).setApiBaseUrl(normalized);
    }
  }
}
