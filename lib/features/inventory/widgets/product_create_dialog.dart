import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/models/category.dart';
import 'category_picker_dialog.dart';
import 'image_picker_field.dart';
import '../../../core/stock/product_checks.dart';
import '../../../data/api/api_client.dart';
import '../../../shared/app_ui.dart';
import '../checks/product_draft.dart';
import '../checks/sheet_parts.dart';
import '../checks/stock_sheets.dart';
import '../checks/till_stock_desk.dart';
import '../../../shared/toast.dart';
import 'product_edit_dialog.dart';

/// Create a brand-new product. Offline-first: if the server is unreachable,
/// we still create a local-only row with a `local-*` ID and queue the POST.
/// The next online pullFromServer reconciles by replacing the local cache.
class ProductCreateDialog extends ConsumerStatefulWidget {
  const ProductCreateDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog(
      context: context,
      builder: (_) => const ProductCreateDialog(),
    );
  }

  @override
  ConsumerState<ProductCreateDialog> createState() =>
      _ProductCreateDialogState();
}

class _ProductCreateDialogState extends ConsumerState<ProductCreateDialog> with CheckGate {
  final _formKey = GlobalKey<FormState>();
  late final _nameCtrl = TextEditingController()
    // Rebuild on name change so the AI button enables/disables in sync
    // with whether there's anything to feed the model.
    ..addListener(() => setState(() {}));
  final _skuCtrl = TextEditingController();
  final _barcodeCtrl = TextEditingController();
  final _brandCtrl = TextEditingController();
  late final _draft = ProductDraft(name: _nameCtrl, sku: _skuCtrl, barcode: _barcodeCtrl);
  String? _error;
  final _reorderCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  String get _unitOfMeasure => _draft.kg ? 'kg' : 'unit';
  Category? _category;
  List<String> _imagePaths = const [];
  bool _busy = false;
  bool _generatingDescription = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _skuCtrl.dispose();
    _barcodeCtrl.dispose();
    _brandCtrl.dispose();
    _draft.dispose();
    _reorderCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // One click, one write. The flag below is only read when this dialog
    // rebuilds, a frame later, so a double-click still reaches this
    // callback twice. Checking it here is what actually stops it.
    if (_busy) return;
    if (!_formKey.currentState!.validate()) return;
    // Category is required by the backend.
    if (_category == null) {
      Toaster.of(context).show('Choose a category', problem: true);
      return;
    }
    final problem = _draft.cost.problem ??
        (_draft.price.text.trim().isEmpty ? 'Enter what you sell it for.' : null);
    setState(() => _error = problem);
    if (problem != null || !passChecks()) return;
    setState(() => _busy = true);
    final cost = _draft.cost.each > 0 ? _draft.cost.patch : null;
    try {
      final repo = ref.read(productsRepositoryProvider);
      final created = await repo.createProduct(
        name: _nameCtrl.text.trim(),
        sku: _skuCtrl.text.trim(),
        barcode: _emptyToNull(_barcodeCtrl.text),
        brand: _emptyToNull(_brandCtrl.text),
        categoryId: _category!.id,
        price: _draft.priceValue,
        costPrice: cost?.cost,
        unitsPerBox: cost?.perCrate,
        boxCost: cost?.cratePrice,
        initialStock: _draft.openingStock,
        reorderPoint: double.tryParse(_reorderCtrl.text),
        description: _descCtrl.text.trim().isEmpty
            ? null
            : _descCtrl.text.trim(),
        unitOfMeasure: _unitOfMeasure,
        imagePaths: _imagePaths,
      );
      // Kick off drain in case we fell back to local + queue.
      ref.read(syncEngineProvider).drain();
      if (mounted) {
        Navigator.of(context).pop();
        Toaster.of(context).show(created.id.startsWith('local-')
                  ? 'Saved "${created.name}"\nIt goes to your shop when you are back online.'
                  : 'Created "${created.name}"');
      }
    } catch (e) {
      if (mounted) {
        Toaster.of(context).show(
          e is ApiException ? e.message : 'Could not save the product\nTry again.',
          problem: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  List<Check> get checks => _draft.name.text.trim().isEmpty && _draft.priceValue == 0
      ? const []
      : _draft.checks(ref.read(stockDeskProvider));

  Future<void> _fix(CheckFix fix) async {
    if (fix.kind != FixKind.open) {
      setState(() => _draft.apply(fix));
      return;
    }
    final desk = ref.read(stockDeskProvider);
    final all = await ref.read(productsRepositoryProvider).watchAll().first;
    final other = all.where((p) => p.id == fix.productId).firstOrNull;
    if (other == null || !mounted) return;
    final item = checkItemOf(other);
    if (item.archived || !item.counted) {
      await ProductEditDialog.show(context, other);
    } else if (await openStockSheet(context, desk, item) && mounted) {
      // It was a delivery of something already in the shop.
      Navigator.of(context).pop();
    }
  }

  Widget _checksAt(Set<CheckField> at) => checkList(_fix, at: at);

  void _changed() => setState(() => _error = null);

  String? _emptyToNull(String s) => s.trim().isEmpty ? null : s.trim();

  /// Ask the backend's Gemini integration to draft a description from the
  /// product name (+ category name if picked). Online-only — gated by the
  /// sync engine's `online` flag in the UI.
  Future<void> _generateDescription() async {
    // Each run costs an AI call against the store's quota.
    if (_generatingDescription) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      Toaster.of(context).show('Enter a product name first', problem: true);
      return;
    }
    setState(() => _generatingDescription = true);
    try {
      final ai = ref.read(aiServiceProvider);
      final text = await ai.generateDescription(
        productName: name,
        category: _category?.name,
      );
      if (!mounted) return;
      setState(() => _descCtrl.text = text);
    } catch (e) {
      if (mounted) {
        Toaster.of(context).show(_aiErrorMessage(e), problem: true);
      }
    } finally {
      if (mounted) setState(() => _generatingDescription = false);
    }
  }

  String _aiErrorMessage(Object e) {
    final msg = e.toString();
    if (msg.contains('quota')) return 'AI quota reached for today — try again later.';
    if (msg.contains('Cannot reach') || msg.contains('Network')) {
      return 'AI needs an internet connection.';
    }
    return 'Couldn\'t generate description: $msg';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Compared with everything in the shop, so it has to be here.
    ref.watch(checkItemsProvider);
    watchChecks();
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 720),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(scheme),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                    AppTokens.s6, AppTokens.s2, AppTokens.s6, AppTokens.s2,
                  ),
                  child: _formBody(scheme),
                ),
              ),
              _footer(scheme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(ColorScheme scheme) => DialogHeader(
        title: 'New product',
        onClose: _busy ? () {} : null,
      );

  Widget _formBody(ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('Identity', scheme),
        const SizedBox(height: AppTokens.s3),
        LabeledField(
          label: 'Name',
          required: true,
          child: TextFormField(
            controller: _nameCtrl,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'e.g. Coca-Cola 500ml'),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Name is required' : null,
          ),
        ),
        const SizedBox(height: AppTokens.s3),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: LabeledField(
                label: 'SKU',
                required: true,
                child: TextFormField(
                  controller: _skuCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(hintText: 'COKE-500'),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'SKU is required'
                      : null,
                ),
              ),
            ),
            const SizedBox(width: AppTokens.s3),
            Expanded(
              child: LabeledField(
                label: 'Barcode',
                child: TextFormField(
                  controller: _barcodeCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(hintText: 'Optional'),
                ),
              ),
            ),
          ],
        ),
        _checksAt(const {CheckField.name, CheckField.barcode, CheckField.sku}),
        const SizedBox(height: AppTokens.s3),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: LabeledField(
                label: 'Brand',
                child: TextFormField(
                  controller: _brandCtrl,
                  decoration: const InputDecoration(hintText: 'Optional'),
                ),
              ),
            ),
            const SizedBox(width: AppTokens.s3),
            Expanded(
              child: LabeledField(
                label: 'Category',
                required: true,
                child: _categoryPickerField(scheme),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppTokens.s5),
        _sectionTitle('Cost and price', scheme),
        const SizedBox(height: AppTokens.s3),
        SoldBy(kg: _draft.kg, onChanged: (kg) => setState(() => _draft.kg = kg)),
        const SizedBox(height: AppTokens.s3),
        DraftMoney(draft: _draft, desk: ref.read(stockDeskProvider), onChanged: _changed),
        _checksAt(const {CheckField.price}),
        ErrorLine(_error),
        const SizedBox(height: AppTokens.s5),
        _sectionTitle('Inventory', scheme),
        const SizedBox(height: AppTokens.s3),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 2, child: OpeningStock(draft: _draft, onChanged: _changed)),
            const SizedBox(width: AppTokens.s3),
            Expanded(
              child: LabeledField(
                label: 'Reorder point',
                helper: 'Low-stock threshold',
                child: TextFormField(
                  controller: _reorderCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                  ],
                  decoration: const InputDecoration(hintText: 'Optional'),
                  validator: (v) {
                    if (v == null || v.isEmpty) return null;
                    final p = double.tryParse(v);
                    if (p == null) return 'Must be a number';
                    if (p < 0) return 'Cannot be negative';
                    return null;
                  },
                ),
              ),
            ),
          ],
        ),
        _checksAt(const {CheckField.stock}),
        const SizedBox(height: AppTokens.s5),
        _sectionTitle('Photos', scheme),
        const SizedBox(height: AppTokens.s3),
        ImagePickerField(
          paths: _imagePaths,
          onChanged: (next) => setState(() => _imagePaths = next),
        ),

        const SizedBox(height: AppTokens.s5),
        Row(
          children: [
            Expanded(child: _sectionTitle('Description', scheme)),
            _generateWithAiButton(scheme),
          ],
        ),
        const SizedBox(height: AppTokens.s3),
        TextFormField(
          controller: _descCtrl,
          maxLines: 3,
          minLines: 2,
          decoration: const InputDecoration(
            hintText: 'Optional notes for staff or receipts',
          ),
        ),
      ],
    );
  }

  Widget _categoryPickerField(ColorScheme scheme) => PickerField(
        value: _category?.name,
        hint: 'Pick a category',
        icon: Symbols.folder_rounded,
        onTap: () async {
          final picked = await CategoryPickerDialog.show(context, currentId: _category?.id);
          if (picked == null) return;
          setState(() => _category = picked.id.isEmpty ? null : picked);
        },
      );

  Widget _sectionTitle(String text, ColorScheme scheme) => SectionLabel(text);

  /// "Generate with AI" pill button. Disabled when offline or while the
  /// name field is empty — both states have informative tooltips so it's
  /// clear what's blocking.
  Widget _generateWithAiButton(ColorScheme scheme) {
    final online = ref.watch(
      syncStatusProvider.select((s) => s.asData?.value.online ?? true),
    );
    final hasName = _nameCtrl.text.trim().isNotEmpty;
    final enabled = online && hasName && !_generatingDescription;
    final tooltip = !online
        ? 'AI needs an internet connection'
        : (!hasName ? 'Enter a product name first' : 'Draft a description with AI');
    return Tooltip(
      message: tooltip,
      child: TextButton.icon(
        onPressed: enabled ? _generateDescription : null,
        icon: _generatingDescription
            ? const BusyDot(size: 14)
            : Icon(
                Symbols.auto_awesome_rounded,
                size: 14,
                color: enabled ? scheme.primary : scheme.onSurfaceVariant,
              ),
        label: Text(
          _generatingDescription ? 'Writing…' : 'Generate with AI',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: enabled ? scheme.primary : scheme.onSurfaceVariant,
          ),
        ),
        style: TextButton.styleFrom(
          padding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          minimumSize: const Size(0, 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }

  Widget _footer(ColorScheme scheme) {
    return DialogFooter(
      note: DialogFooter.offlineNote,
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy ? const BusyDot() : Text(saveLabel(checksWaiting, 'Create product')),
        ),
      ],
    );
  }
}
