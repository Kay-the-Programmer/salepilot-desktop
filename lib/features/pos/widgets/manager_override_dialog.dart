import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme.dart';
import '../../../data/api/api_client.dart';
import '../../../data/repositories/overrides_repository.dart';

/// "Fetch a manager."
///
/// Shown when the store's limits put an action out of the cashier's hands. The
/// manager types their own PIN — the cashier does not learn it and is not asked
/// to hand the till over, which is the whole point of a PIN rather than a
/// second sign-in.
///
/// Returns the granted authorisation, or null if it was cancelled. The caller
/// spends the id on the one call it was granted for; it is single-use and the
/// server rechecks the amount, so an approval for 20% off cannot be re-aimed at
/// 90%.
///
/// Mirrors `salepilot/components/sales/ManagerOverrideModal.tsx`.
Future<GrantedOverride?> showManagerOverrideDialog(
  BuildContext context, {
  required OverrideAction action,
  required double amount,
  required String amountLabel,
  String? message,
}) {
  return showDialog<GrantedOverride>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ManagerOverrideDialog(
      action: action,
      amount: amount,
      amountLabel: amountLabel,
      message: message,
    ),
  );
}

class _ManagerOverrideDialog extends ConsumerStatefulWidget {
  const _ManagerOverrideDialog({
    required this.action,
    required this.amount,
    required this.amountLabel,
    this.message,
  });

  final OverrideAction action;
  final double amount;
  final String amountLabel;
  final String? message;

  @override
  ConsumerState<_ManagerOverrideDialog> createState() =>
      _ManagerOverrideDialogState();
}

class _ManagerOverrideDialogState
    extends ConsumerState<_ManagerOverrideDialog> {
  final _pin = TextEditingController();
  final _reason = TextEditingController();
  final _pinFocus = FocusNode();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // A manager has walked over to type this. The field is ready for them.
    WidgetsBinding.instance.addPostFrameCallback((_) => _pinFocus.requestFocus());
  }

  @override
  void dispose() {
    _pin.dispose();
    _reason.dispose();
    _pinFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    // A manager PIN is single-use: spending it twice burns the approval the
    // cashier is still standing there waiting for.
    if (_busy) return;
    final pin = _pin.text.trim();
    if (pin.isEmpty) {
      setState(() => _error = 'Enter the manager PIN.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final granted = await ref
          .read(overridesRepositoryProvider)
          .authorize(
            action: widget.action,
            amount: widget.amount,
            pin: pin,
            reason: _reason.text.trim(),
          );
      if (mounted) Navigator.of(context).pop(granted);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        // A wrong PIN is the ordinary case and the server says so plainly. No
        // connection is the other one, and it needs different words: there is
        // nothing a manager can do about it at this till.
        _error = e.statusCode == null
            ? 'No connection to the server, so an approval cannot be checked.'
            : e.message;
        _pin.clear();
      });
      _pinFocus.requestFocus();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not check that PIN.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return AlertDialog(
      title: const Text('A manager must approve this'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.message ??
                  'This store asks a manager about ${widget.action.label}.',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'For approval',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  Text(
                    widget.amountLabel,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _pin,
              focusNode: _pinFocus,
              autofocus: true,
              obscureText: true,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(12),
              ],
              decoration: const InputDecoration(
                labelText: 'Manager PIN',
                hintText: 'Typed by the manager, not the cashier',
              ),
              onSubmitted: (_) => _busy ? null : _submit(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _reason,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Reason (optional)',
                hintText: 'Goes on the audit trail',
              ),
              onSubmitted: (_) => _busy ? null : _submit(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: scheme.error, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  height: 16,
                  width: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Approve'),
        ),
      ],
    );
  }
}
