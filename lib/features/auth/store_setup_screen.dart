import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/branding.dart';
import '../../core/theme.dart';
import 'auth_controller.dart';

/// Opens a shop for an account that has none. A new owner used to be told
/// there was nothing to do here and sent to the website.
class StoreSetupScreen extends ConsumerStatefulWidget {
  const StoreSetupScreen({super.key});

  /// The same ids the web and Android sign-ups send. They are not cosmetic:
  /// the server turns `food_beverage`, `cafe` and `bar_pub` into a menu with
  /// open bills, and seeds each type's starter categories from the id.
  static const businessTypes = <(String, String)>[
    ('retail_grocery', 'Grocery & Supermarket'),
    ('retail_fashion', 'Fashion & Apparel'),
    ('retail_electronics', 'Electronics & Gadgets'),
    ('food_beverage', 'Restaurant'),
    ('cafe', 'Cafe / Coffee Shop'),
    ('bar_pub', 'Bar / Pub'),
    ('pharmacy', 'Pharmacy & Health'),
    ('hardware', 'Hardware & Auto'),
    ('other', 'Other'),
  ];

  @override
  ConsumerState<StoreSetupScreen> createState() => _StoreSetupScreenState();
}

class _StoreSetupScreenState extends ConsumerState<StoreSetupScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _referral = TextEditingController();
  final _types = <String>{};
  String? _missing;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _referral.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final missing = _name.text.trim().length < 2
        ? 'Give your shop a name.'
        : _types.isEmpty
            ? 'Pick what kind of business this is.'
            : null;
    setState(() => _missing = missing);
    if (missing != null) return;
    await ref.read(authStateProvider.notifier).registerStore(
          name: _name.text.trim(),
          businessTypes: _types.toList(),
          phone: _phone.text,
          address: _address.text,
          referralCode: _referral.text,
        );
    // On success the session gains a shop and the app shows the till.
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authStateProvider);
    final scheme = Theme.of(context).colorScheme;
    final error = _missing ?? auth.error;
    const gap = SizedBox(height: AppTokens.s3);

    return Scaffold(
      backgroundColor: scheme.surface,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppTokens.s8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Align(alignment: Alignment.centerLeft, child: SalePilotLogo.icon(size: 40)),
                const SizedBox(height: AppTokens.s6),
                Text('Set up your shop', style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: AppTokens.s2),
                Text(
                  'Your free trial starts now. You can change all of this later in Settings.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: AppTokens.s6),
                TextField(
                  controller: _name,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Shop name'),
                ),
                const SizedBox(height: AppTokens.s4),
                const Text('What do you sell? Pick all that apply.',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: AppTokens.s2),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (id, label) in StoreSetupScreen.businessTypes)
                      FilterChip(
                        label: Text(label),
                        selected: _types.contains(id),
                        onSelected: (on) =>
                            setState(() => on ? _types.add(id) : _types.remove(id)),
                      ),
                  ],
                ),
                const SizedBox(height: AppTokens.s4),
                TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Phone (optional)'),
                ),
                gap,
                TextField(
                  controller: _address,
                  decoration: const InputDecoration(labelText: 'Address (optional)'),
                ),
                gap,
                TextField(
                  controller: _referral,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'Referral code (optional)'),
                  onSubmitted: (_) => _open(),
                ),
                if (error != null) ...[
                  const SizedBox(height: AppTokens.s4),
                  Text(error, style: TextStyle(color: scheme.error)),
                ],
                const SizedBox(height: AppTokens.s6),
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: auth.loading ? null : _open,
                    child: Text(auth.loading ? 'Opening your shop…' : 'Open my shop'),
                  ),
                ),
                const SizedBox(height: AppTokens.s4),
                Text(
                  'Joining a shop someone else runs? Ask them to add your email under Team, then '
                  'sign in again.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                ),
                TextButton(
                  onPressed: auth.loading
                      ? null
                      : () => ref.read(authStateProvider.notifier).logout(),
                  child: const Text('Sign out'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
