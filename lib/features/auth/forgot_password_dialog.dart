import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api/api_client.dart';
import '../../shared/tap_guard.dart';
import 'auth_controller.dart';

/// Emails a link for choosing a new password. The link opens the website, so
/// there is nothing more to type here: the person comes back and signs in.
class ForgotPasswordDialog extends ConsumerStatefulWidget {
  const ForgotPasswordDialog({super.key, this.email = ''});

  final String email;

  @override
  ConsumerState<ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends ConsumerState<ForgotPasswordDialog> {
  late final _email = TextEditingController(text: widget.email);
  bool _sending = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    final email = _email.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = 'Enter the email you sign in with.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    String? error;
    try {
      await ref.read(authRepositoryProvider).forgotPassword(email);
    } on ApiException catch (e) {
      error = e.message;
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _error = error;
      _sent = error == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_sent) {
      return AlertDialog(
        title: const Text('Check your email'),
        content: Text(
          'If ${_email.text.trim()} has a SalePilot account, a link to choose a new password is on '
          'its way. Open it on any device, then come back here and sign in.',
        ),
        actions: [
          FilledButton(onPressed: () => popOnce(context), child: const Text('Back to sign in')),
        ],
      );
    }
    return AlertDialog(
      title: const Text('Reset your password'),
      content: SizedBox(
        width: 360,
        child: TextField(
          controller: _email,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(labelText: 'Email', errorText: _error),
          onSubmitted: (_) => _send(),
        ),
      ),
      actions: [
        TextButton(onPressed: () => popOnce(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _sending ? null : _send,
          child: Text(_sending ? 'Sending…' : 'Email me a link'),
        ),
      ],
    );
  }
}
