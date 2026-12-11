import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/api/api_client.dart';
import '../../../data/models/customer.dart';
import '../cart_controller.dart';

String _digits(String? value) => (value ?? '').replaceAll(RegExp(r'\D'), '');

/// The part of a number that identifies the person, for comparing two numbers
/// that were written differently.
///
/// 0977 123456 and +260 977 123456 are one phone, and a shop will write a
/// regular's number both ways within the same week. The country code and the
/// trunk "0" are the whole difference, so the comparison is on the last nine
/// digits. Mirrors the web till and the match the server makes when a sale
/// lands, so no two of them disagree about whether two numbers are the same
/// person.
String _phoneKey(String? value) {
  final digits = _digits(value);
  return digits.length > 9 ? digits.substring(digits.length - 9) : digits;
}

/// Are these two numbers the same person's? Blank and too-short never match.
bool _samePhone(String? a, String? b) {
  final key = _phoneKey(a);
  return key.length >= 7 && key == _phoneKey(b);
}

/// Who the sale is for — found, or taken down at the counter and saved.
///
/// The ONE customer surface at the till. A number, a name, and Save: the
/// number is what the shop uses afterwards (a receipt, a reminder about an
/// unpaid invoice), so it comes first and it is what a regular is matched on —
/// typing a number the shop already has attaches that customer instead of
/// writing a second record for the same person. Saving puts them into
/// Customers and onto the sale in the same click.
///
/// Returns the attached [Customer], or null if the cashier backed out.
class CustomerCaptureDialog extends ConsumerStatefulWidget {
  const CustomerCaptureDialog({super.key, required this.customers, this.reason});

  final List<Customer> customers;

  /// Why the till is asking, when it is asking for something specific — an
  /// invoice has to be billed to somebody.
  final String? reason;

  static Future<Customer?> show(
    BuildContext context, {
    required List<Customer> customers,
    String? reason,
  }) {
    return showDialog<Customer>(
      context: context,
      builder: (_) => CustomerCaptureDialog(customers: customers, reason: reason),
    );
  }

  @override
  ConsumerState<CustomerCaptureDialog> createState() => _CustomerCaptureDialogState();
}

class _CustomerCaptureDialogState extends ConsumerState<CustomerCaptureDialog> {
  final _phone = TextEditingController();
  final _name = TextEditingController();
  final _email = TextEditingController();

  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // A number already typed against this sale is the obvious starting point.
    _phone.text = ref.read(cartProvider).customerPhone ?? '';
  }

  @override
  void dispose() {
    _phone.dispose();
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  String get _phoneDigits => _digits(_phone.text);
  String get _typedName => _name.text.trim();

  /// A number is enough on its own — the customer is then named the way the
  /// server names one. So is a name alone, for a regular whose number the shop
  /// already has written down elsewhere.
  bool get _canSave =>
      !_saving && (_phoneDigits.length >= 7 || _typedName.length >= 2);

  /// Both fields search the shop's customers, so a regular is found by
  /// whichever of the two the cashier was given. With nothing typed yet the
  /// whole list is there to pick from — an invoice has to be billed to
  /// somebody, and making the cashier guess at a name before they can see one
  /// is not a search, it is a memory test.
  List<Customer> get _matches {
    final name = _typedName.toLowerCase();
    if (_phoneDigits.length < 3 && name.length < 2) return widget.customers;
    return widget.customers
        .where((c) {
          // Found by however the number was written: the shop's copy may be
          // in local form and the one being typed international, or the other
          // way round.
          final needle = _phoneKey(_phone.text).replaceFirst(RegExp(r'^0+'), '');
          final byPhone = _phoneDigits.length >= 3 &&
              _digits(c.phone).isNotEmpty &&
              (_digits(c.phone).contains(_phoneDigits) ||
                  (needle.length >= 3 && _phoneKey(c.phone).contains(needle)));
          final byName = name.length >= 2 &&
              (c.name.toLowerCase().contains(name) ||
                  (c.email ?? '').toLowerCase().contains(name));
          return byPhone || byName;
        })
        .toList();
  }

  /// True while the list is simply the shop's customers, not a search result.
  bool get _browsing => _phoneDigits.length < 3 && _typedName.length < 2;

  void _attach(Customer customer) {
    ref.read(cartProvider.notifier).setCustomer(customer);
    Navigator.pop(context, customer);
  }

  Future<void> _save() async {
    // One click, one write. The flag below is only read when this dialog
    // rebuilds, a frame later, so a double-click still reaches this
    // callback twice. Checking it here is what actually stops it.
    if (_saving) return;
    if (!_canSave) return;

    // Already on the books under this number: attach them rather than making
    // a second record for the same person.
    if (_phoneDigits.length >= 7) {
      for (final existing in widget.customers) {
        if (_samePhone(existing.phone, _phone.text)) {
          _attach(existing);
          return;
        }
      }
    }

    final phone = _phone.text.trim();
    final email = _email.text.trim();
    if (email.isNotEmpty && !email.contains('@')) {
      setState(() => _error = 'That email address is not valid.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final created = await ref.read(customersRepositoryProvider).createCustomer(
            name: _typedName.isEmpty ? 'Customer $phone' : _typedName,
            phone: phone.isEmpty ? null : phone,
            email: email.isEmpty ? null : email,
          );
      if (!mounted) return;
      // The number goes on the sale as well as on the customer: a customer
      // saved with no connection holds a local id the server has never seen,
      // and the number is what lets the server match or create the right
      // record when the sale lands.
      ref.read(cartProvider.notifier).setCustomerPhone(phone.isEmpty ? null : phone);
      _attach(created);
    } on ApiException catch (e) {
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (e) {
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final attached = ref.watch(cartProvider).customer;
    final matches = _matches;

    return AlertDialog(
      title: const Text('Customer', style: TextStyle(fontSize: 17)),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.reason ?? 'Saved to Customers and put on this sale.',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5),
              ),
              const SizedBox(height: AppTokens.s3),

              if (attached != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.person, size: 17, color: scheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              attached.name,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 13),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if ((attached.phone ?? '').isNotEmpty)
                              Text(
                                attached.phone!,
                                style: TextStyle(
                                    color: scheme.onSurfaceVariant, fontSize: 11.5),
                              ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () {
                                ref.read(cartProvider.notifier).setCustomer(null);
                                ref.read(cartProvider.notifier).setCustomerPhone(null);
                                _phone.clear();
                                _name.clear();
                                setState(() => _error = null);
                              },
                        child: const Text('Remove', style: TextStyle(fontSize: 12.5)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppTokens.s3),
              ],

              TextField(
                controller: _phone,
                autofocus: attached == null,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                style: const TextStyle(fontSize: 13),
                decoration: const InputDecoration(
                  labelText: 'Phone number',
                  prefixIcon: Icon(Icons.phone_outlined, size: 17),
                  isDense: true,
                ),
                onChanged: (_) => setState(() => _error = null),
              ),
              const SizedBox(height: AppTokens.s2),
              TextField(
                controller: _name,
                textInputAction: TextInputAction.next,
                textCapitalization: TextCapitalization.words,
                style: const TextStyle(fontSize: 13),
                decoration: const InputDecoration(
                  labelText: 'Name',
                  prefixIcon: Icon(Icons.badge_outlined, size: 17),
                  isDense: true,
                ),
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _save(),
              ),
              const SizedBox(height: AppTokens.s2),
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                style: const TextStyle(fontSize: 13),
                decoration: const InputDecoration(
                  labelText: 'Email (optional)',
                  prefixIcon: Icon(Icons.mail_outline, size: 17),
                  isDense: true,
                ),
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _save(),
              ),

              if (matches.isNotEmpty) ...[
                const SizedBox(height: AppTokens.s3),
                Text(
                  _browsing ? 'Your customers' : 'Already a customer',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: matches.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: scheme.outlineVariant),
                    itemBuilder: (_, i) {
                      final c = matches[i];
                      return ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                        leading: CircleAvatar(
                          radius: 15,
                          backgroundColor: scheme.primary.withValues(alpha: 0.12),
                          child: Text(
                            c.name.isNotEmpty ? c.name[0].toUpperCase() : '?',
                            style: TextStyle(
                              color: scheme.primary,
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        title: Text(
                          c.name,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                        subtitle: Text(
                          [c.phone, c.email].whereType<String>().join(' · '),
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        trailing: c.storeCredit > 0
                            ? Text(
                                c.storeCredit.toStringAsFixed(2),
                                style: const TextStyle(
                                  color: AppTokens.brandSuccess,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 11.5,
                                ),
                              )
                            : null,
                        onTap: _saving ? null : () => _attach(c),
                      );
                    },
                  ),
                ),
              ],

              if (_error != null) ...[
                const SizedBox(height: AppTokens.s3),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, size: 16, color: scheme.onErrorContainer),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: TextStyle(color: scheme.onErrorContainer, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _canSave ? _save : null,
          child: _saving
              ? const SizedBox(
                  width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Save customer'),
        ),
      ],
    );
  }
}
