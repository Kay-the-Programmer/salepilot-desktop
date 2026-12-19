import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/branding.dart';
import '../../core/theme.dart';
import '../../data/api/api_client.dart';
import 'auth_controller.dart';

/// Two-step "Create your account":
///   1. Collect name/email/password → POST /auth/register (emails an OTP).
///   2. Enter the emailed OTP → verify + sign in. On success the root router
///      shows the POS screen, so we just pop this route.
///
/// Opened with [verifyEmail] and [verifyPassword] it starts at step 2, for a
/// sign-in refused because the address was never confirmed.
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key, this.verifyEmail, this.verifyPassword});

  final String? verifyEmail;
  final String? verifyPassword;

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  late final _emailCtrl = TextEditingController(text: widget.verifyEmail);
  late final _passwordCtrl = TextEditingController(text: widget.verifyPassword);
  final _otpCtrl = TextEditingController();
  bool _obscure = true;
  late bool _otpSent = widget.verifyEmail != null;
  bool _resending = false;
  String? _resent;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _otpCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final ok = await ref.read(authStateProvider.notifier).register(
          name: _nameCtrl.text.trim(),
          email: _emailCtrl.text.trim(),
          password: _passwordCtrl.text,
        );
    if (ok && mounted) setState(() => _otpSent = true);
  }

  Future<void> _verify() async {
    if (_otpCtrl.text.trim().isEmpty) return;
    await ref.read(authStateProvider.notifier).verifyRegistration(
          email: _emailCtrl.text.trim(),
          emailOtp: _otpCtrl.text.trim(),
          password: _passwordCtrl.text,
        );
    // On success the authState flips to signed-in and the listener below pops.
  }

  Future<void> _resend() async {
    if (_resending) return;
    setState(() {
      _resending = true;
      _resent = null;
    });
    String said;
    try {
      await ref.read(authRepositoryProvider).resendVerification(_emailCtrl.text.trim());
      said = 'A new code is on its way.';
    } on ApiException catch (e) {
      said = e.message;
    }
    if (!mounted) return;
    setState(() {
      _resending = false;
      _resent = said;
    });
  }

  void _editEmail() {
    ref.read(authStateProvider.notifier).clearError();
    // Came from the sign-in screen: that is where the address is typed.
    if (widget.verifyEmail != null) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() => _otpSent = false);
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authStateProvider);
    final scheme = Theme.of(context).colorScheme;

    ref.listen(authStateProvider, (prev, next) {
      if (next.isAuthed && mounted) Navigator.of(context).maybePop();
    });

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        backgroundColor: scheme.surface,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: _otpSent
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'Back',
                onPressed: auth.loading ? null : _editEmail,
              )
            : null,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppTokens.s8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const SalePilotLogo.icon(size: 40),
                    const SizedBox(width: 12),
                    Text(
                      'SalePilot',
                      style: Theme.of(context)
                          .textTheme
                          .titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
                const SizedBox(height: AppTokens.s8),
                Text(
                  _otpSent ? 'Verify your email' : 'Create your account',
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
                const SizedBox(height: AppTokens.s2),
                Text(
                  _otpSent
                      ? 'Enter the verification code we sent to ${_emailCtrl.text.trim()}.'
                      : 'Set up your store and start selling in minutes.',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: AppTokens.s8),
                if (_otpSent) _otpStep(auth, scheme) else _registerStep(auth, scheme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _registerStep(AuthState auth, ColorScheme scheme) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _Label('Full name'),
          const SizedBox(height: AppTokens.s2),
          TextFormField(
            controller: _nameCtrl,
            textCapitalization: TextCapitalization.words,
            autofillHints: const [AutofillHints.name],
            decoration: const InputDecoration(
              hintText: 'Jane Doe',
              prefixIcon: Icon(Icons.person_outline_rounded, size: 18),
            ),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Name is required' : null,
          ),
          const SizedBox(height: AppTokens.s4),
          _Label('Email'),
          const SizedBox(height: AppTokens.s2),
          TextFormField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email, AutofillHints.username],
            decoration: const InputDecoration(
              hintText: 'you@company.com',
              prefixIcon: Icon(Icons.alternate_email_rounded, size: 18),
            ),
            validator: (v) {
              if (v == null || v.trim().isEmpty) return 'Email is required';
              if (!v.contains('@')) return 'Enter a valid email';
              return null;
            },
          ),
          const SizedBox(height: AppTokens.s4),
          _Label('Password'),
          const SizedBox(height: AppTokens.s2),
          TextFormField(
            controller: _passwordCtrl,
            obscureText: _obscure,
            autofillHints: const [AutofillHints.newPassword],
            decoration: InputDecoration(
              hintText: 'At least 8 characters',
              prefixIcon: const Icon(Icons.lock_outline_rounded, size: 18),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                  size: 18,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
                tooltip: _obscure ? 'Show password' : 'Hide password',
              ),
            ),
            validator: (v) {
              if (v == null || v.isEmpty) return 'Password is required';
              if (v.length < 8) return 'Must be at least 8 characters';
              return null;
            },
            onFieldSubmitted: (_) => _submit(),
          ),
          if (auth.error != null) ...[
            const SizedBox(height: AppTokens.s4),
            _ErrorBanner(message: auth.error!),
          ],
          const SizedBox(height: AppTokens.s6),
          _primaryButton(
            label: 'Create account',
            loading: auth.loading,
            onPressed: _submit,
          ),
          const SizedBox(height: AppTokens.s4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'Already have an account?',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
              TextButton(
                onPressed: auth.loading ? null : () => Navigator.of(context).maybePop(),
                child: const Text('Sign in'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _otpStep(AuthState auth, ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Label('Verification code'),
        const SizedBox(height: AppTokens.s2),
        TextField(
          controller: _otpCtrl,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          autofocus: true,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            letterSpacing: 8,
          ),
          decoration: const InputDecoration(
            counterText: '',
            hintText: '••••••',
          ),
          onSubmitted: (_) => _verify(),
          onChanged: (_) => setState(() {}),
        ),
        if (auth.error != null) ...[
          const SizedBox(height: AppTokens.s4),
          _ErrorBanner(message: auth.error!),
        ],
        const SizedBox(height: AppTokens.s6),
        _primaryButton(
          label: 'Verify & continue',
          loading: auth.loading,
          onPressed: _otpCtrl.text.trim().isEmpty ? null : _verify,
        ),
        const SizedBox(height: AppTokens.s4),
        Text(
          "Didn't get the email? Check your spam folder, or go back to confirm "
          'your address.',
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12, height: 1.5),
        ),
        const SizedBox(height: AppTokens.s2),
        if (_resent != null)
          Text(_resent!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)),
        TextButton(
          onPressed: auth.loading || _resending ? null : _resend,
          child: Text(_resending ? 'Sending…' : 'Send the code again'),
        ),
        TextButton(
          onPressed: auth.loading ? null : _editEmail,
          child: const Text('Use a different email'),
        ),
      ],
    );
  }

  Widget _primaryButton({
    required String label,
    required bool loading,
    required VoidCallback? onPressed,
  }) {
    return SizedBox(
      height: 48,
      child: FilledButton(
        onPressed: loading ? null : onPressed,
        style: FilledButton.styleFrom(
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, letterSpacing: -0.1),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusMd)),
        ),
        child: loading
            ? const SizedBox(
                height: 18,
                width: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              )
            : Text(label),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurface,
        fontSize: 13,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppTokens.s3),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: scheme.error.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, color: scheme.error, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: scheme.onErrorContainer,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
