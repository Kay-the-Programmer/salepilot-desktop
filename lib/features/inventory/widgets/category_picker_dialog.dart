import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../data/api/api_client.dart';
import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/models/category.dart';
import '../../../shared/app_ui.dart';
import '../../../shared/toast.dart';

/// Pops a sheet to pick (or create) a category. Returns the chosen
/// [Category], or `null` if the user cancelled / cleared the selection.
///
/// To support "no category", the dialog has a "None" option that resolves
/// to a [Category] with empty id — callers should treat that as "clear".
class CategoryPickerDialog extends ConsumerStatefulWidget {
  const CategoryPickerDialog({super.key, this.currentId});
  final String? currentId;

  static Future<Category?> show(BuildContext context, {String? currentId}) {
    return showDialog<Category?>(
      context: context,
      builder: (_) => CategoryPickerDialog(currentId: currentId),
    );
  }

  @override
  ConsumerState<CategoryPickerDialog> createState() =>
      _CategoryPickerDialogState();
}

class _CategoryPickerDialogState extends ConsumerState<CategoryPickerDialog> {
  final _search = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }
  bool _creating = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final categoriesAsync = ref.watch(categoriesListProvider);

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 600),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(scheme),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppTokens.s4, AppTokens.s4, AppTokens.s4, AppTokens.s2,
              ),
              child: AppSearchField(
                controller: _search,
                autofocus: true,
                hint: 'Search, or type a new one',
                onChanged: (v) => setState(() => _q = v),
              ),
            ),
            Flexible(
              child: categoriesAsync.when(
                data: (cats) => _list(scheme, cats),
                loading: () =>
                    const Center(child: CircularProgressIndicator()),
                error: (e, _) =>
                    Center(child: Text('Error: $e')),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppTokens.s3),
              child: Row(
                children: [
                  TextButton.icon(
                    icon: const Icon(Symbols.block_rounded),
                    label: const Text('No category'),
                    onPressed: () => Navigator.of(context)
                        .pop(Category(id: '', name: '')),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(null),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(ColorScheme scheme) => const DialogHeader(title: 'Category');

  Widget _list(ColorScheme scheme, List<Category> all) {
    final q = _q.trim().toLowerCase();
    final filtered = q.isEmpty
        ? all
        : all.where((c) => c.name.toLowerCase().contains(q)).toList();

    // If the user typed text that exactly matches no existing category,
    // surface a "Create" affordance at the top.
    final exactMatch = filtered.any((c) => c.name.toLowerCase() == q);
    final showCreate = q.isNotEmpty && !exactMatch;

    if (filtered.isEmpty && !showCreate) {
      return const EmptyState(
        icon: Symbols.folder_rounded,
        title: 'No categories yet',
        message: 'Type a name above to create one.',
      );
    }

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(horizontal: AppTokens.s3),
      children: [
        if (showCreate) _createTile(scheme, _q.trim()),
        ...filtered.map((c) => _categoryTile(scheme, c)),
      ],
    );
  }

  Widget _createTile(ColorScheme scheme, String name) => ListTile(
        leading: Icon(Symbols.add_rounded, color: scheme.primary),
        title: Text('Create "$name"', style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600)),
        trailing: _creating ? const BusyDot() : null,
        onTap: _creating ? null : () => _createAndReturn(name),
      );

  Widget _categoryTile(ColorScheme scheme, Category c) {
    final selected = c.id == widget.currentId;
    return ListTile(
      selected: selected,
      leading: Icon(Symbols.folder_rounded, fill: selected ? 1 : 0),
      title: Text(c.name),
      trailing: selected ? const Icon(Symbols.check_rounded) : null,
      onTap: () => Navigator.of(context).pop(c),
    );
  }

  Future<void> _createAndReturn(String name) async {
    // Two clicks used to create the category twice and pop twice.
    if (_creating) return;
    setState(() => _creating = true);
    try {
      final c = await ref
          .read(categoriesRepositoryProvider)
          .createCategory(name: name);
      if (mounted) Navigator.of(context).pop(c);
    } catch (e) {
      if (mounted) {
        Toaster.of(context).show(
          e is ApiException ? e.message : 'Could not add the category\nTry again.',
          problem: true,
        );
        setState(() => _creating = false);
      }
    }
  }
}

/// Watch all categories.
final categoriesListProvider = StreamProvider<List<Category>>((ref) {
  return ref.watch(categoriesRepositoryProvider).watchAll();
});
