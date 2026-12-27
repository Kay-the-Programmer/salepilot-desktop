import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../app_providers.dart';
import '../auth/auth_controller.dart';
import '../../core/phone.dart';
import '../../core/theme.dart';
import '../../core/url_launcher.dart';
import '../../data/api/api_client.dart';
import '../../data/models/customer.dart';
import '../../data/models/store_settings.dart';
import '../../shared/currency.dart';
import '../pos/pos_data_controller.dart';
import 'collect_screen.dart';
import '../../shared/app_ui.dart';
import '../../shared/toast.dart';

/// Customers: the shop's list, the web's Customers place and the phone's.
///
/// Search, what each one owes and holds in credit, a call or a WhatsApp,
/// and — for someone who owes — straight to Collect.
class CustomersScreen extends ConsumerStatefulWidget {
  const CustomersScreen({super.key});

  @override
  ConsumerState<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends ConsumerState<CustomersScreen> {
  final _search = TextEditingController();
  bool _owingOnly = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<Customer> _filter(List<Customer> all) {
    final t = _search.text.trim().toLowerCase();
    final needle = phoneKey(t).replaceFirst(RegExp(r'^0+'), '');
    final out = all.where((c) {
      if (_owingOnly && c.accountBalance <= 0.004) return false;
      if (t.isEmpty) return true;
      return c.name.toLowerCase().contains(t) || (needle.length >= 3 && phoneDigits(c.phone).contains(needle));
    }).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  String _international(String phone) {
    final d = phoneDigits(phone);
    return d.startsWith('0') ? '260${d.substring(1)}' : d;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final data = ref.watch(posDataProvider);
    final settings = data.settings ?? StoreSettings();
    String money(double v) => formatCurrency(v, settings);
    final all = data.customers;
    final shown = _filter(all);
    final isOwner = ref.watch(authStateProvider).session?.user.isStoreAdmin == true;

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: AppTokens.s5,
        title: const Text('Customers'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Symbols.refresh_rounded),
            onPressed: () => ref.read(posDataProvider.notifier).refresh(),
          ),
          FilledButton.icon(
            onPressed: () => _add(context),
            icon: const Icon(Symbols.person_add_rounded),
            label: const Text('Add customer'),
          ),
          const SizedBox(width: AppTokens.s4),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppTokens.s4, AppTokens.s4, AppTokens.s4, AppTokens.s2),
              child: AppSearchField(
                controller: _search,
                hint: 'Search ${all.length} customer${all.length == 1 ? '' : 's'}',
                onChanged: (_) => setState(() {}),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppTokens.s4),
              child: FilterPills<bool>(
                options: const {false: 'All', true: 'Owes'},
                value: _owingOnly,
                onChanged: (v) => setState(() => _owingOnly = v),
              ),
            ),
            Expanded(
              child: shown.isEmpty
                  ? all.isEmpty
                      ? const EmptyState(
                          icon: Symbols.group_rounded,
                          title: 'No customers yet',
                          message: 'Add one here, or take their name and number at the till.',
                        )
                      : _owingOnly && _search.text.trim().isEmpty
                          ? const EmptyState(
                              icon: Symbols.check_circle_rounded,
                              title: 'Nobody owes you anything',
                            )
                          : const EmptyState(icon: Symbols.search_off_rounded, title: 'No customer matches')
                  : ListView.separated(
                      padding: const EdgeInsets.all(AppTokens.s4),
                      itemCount: shown.length,
                      separatorBuilder: (_, _) => const SizedBox.shrink(),
                      itemBuilder: (context, i) {
                        final c = shown[i];
                        final owes = c.accountBalance > 0.004;
                        final phone = c.phone;
                        final canMark = settings.wholesaleEnabled && isOwner;
                        final hasPhone = phone != null && phone.isNotEmpty;
                        return AppRow(
                          leading: InitialAvatar(c.name),
                          title: c.name,
                          subtitle: Text(hasPhone ? phone : 'No phone'),
                          value: owes ? '${money(c.accountBalance)} owed' : null,
                          below: c.storeCredit > 0.004 ? Text('${money(c.storeCredit)} store credit') : null,
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (c.isWholesale) ...[
                              const StatusChip('Wholesale'),
                              const SizedBox(width: AppTokens.s2),
                            ],
                            if (owes) ...[
                              FilledButton.tonal(
                                onPressed: () => CollectScreen.show(context, settings, customerId: c.id),
                                child: const Text('Collect'),
                              ),
                              const SizedBox(width: AppTokens.s1),
                            ],
                            if (hasPhone)
                              IconButton(
                                tooltip: 'WhatsApp',
                                icon: const Icon(Symbols.chat_rounded),
                                onPressed: () => openExternalUrl('https://wa.me/${_international(phone)}'),
                              ),
                            if (hasPhone || canMark)
                              PopupMenuButton<VoidCallback>(
                                tooltip: 'More',
                                icon: const Icon(Symbols.more_vert_rounded),
                                onSelected: (run) => run(),
                                itemBuilder: (_) => [
                                  if (hasPhone)
                                    menuItem(() => openExternalUrl('tel:$phone'), Symbols.call_rounded, 'Call'),
                                  if (canMark)
                                    menuItem(
                                      () => _setWholesale(c, !c.isWholesale),
                                      Symbols.sell_rounded,
                                      c.isWholesale ? 'Charge normal prices' : 'Charge wholesale prices',
                                    ),
                                ],
                              ),
                          ]),
                        );
                      },
                    ),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _setWholesale(Customer c, bool on) async {
    try {
      await ref.read(customersRepositoryProvider).setWholesale(c.id, on);
    } on ApiException catch (e) {
      if (!mounted) return;
      Toaster.of(context).show(e.message, problem: true);
    }
  }

  Future<void> _add(BuildContext context) async {
    final name = TextEditingController();
    final phone = TextEditingController();
    String? error;
    var busy = false;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, setDialog) => AlertDialog(
          title: const Text('Add customer'),
          content: SizedBox(
            width: 380,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Name')),
              const SizedBox(height: AppTokens.s2),
              TextField(controller: phone, decoration: const InputDecoration(labelText: 'Phone', hintText: '0977 123456')),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(error!, style: TextStyle(color: Theme.of(dialog).colorScheme.error)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialog).pop(false), child: const Text('Cancel')),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (name.text.trim().isEmpty) {
                        setDialog(() => error = 'Enter their name.');
                        return;
                      }
                      setDialog(() => busy = true);
                      try {
                        await ref
                            .read(customersRepositoryProvider)
                            .createCustomer(name: name.text.trim(), phone: phone.text.trim());
                        if (dialog.mounted) Navigator.of(dialog).pop(true);
                      } on ApiException catch (e) {
                        setDialog(() {
                          busy = false;
                          error = e.message;
                        });
                      }
                    },
              child: busy ? const BusyDot() : const Text('Save customer'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) await ref.read(posDataProvider.notifier).refresh();
  }
}
