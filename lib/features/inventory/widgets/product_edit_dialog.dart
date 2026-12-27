import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../app_providers.dart';
import '../../../core/theme.dart';
import '../../../data/models/category.dart';
import '../../../data/models/product.dart';
import 'category_picker_dialog.dart';
import '../../../core/stock/product_checks.dart';
import '../../../shared/app_ui.dart';
import '../checks/past_sales.dart';
import '../checks/product_draft.dart';
import '../checks/sheet_parts.dart';
import '../checks/stock_sheets.dart';
import '../checks/till_stock_desk.dart';
import '../../../shared/toast.dart';

/// Edit a product's catalog metadata (name, price, reorder point, etc).
///
/// Intentionally excludes stock and status:
///   - Stock has its own focused stock sheet (`openStockSheet`) with reason codes.
///   - Status (archive/unarchive) is a destructive single-action; deserves
///     its own confirmation flow.
///
/// All changes go through `ProductsRepository.updateProduct()` which is
/// offline-first: writes to local SQLite immediately, enqueues a PUT for
/// the sync engine to push when online.
class ProductEditDialog extends ConsumerStatefulWidget {
  const ProductEditDialog({super.key, required this.product});
  final Product product;

  static Future<void> show(BuildContext context, Product product) {
    return showDialog(
      context: context,
      builder: (_) => ProductEditDialog(product: product),
    );
  }

  @override
  ConsumerState<ProductEditDialog> createState() => _ProductEditDialogState();
}

class _ProductEditDialogState extends ConsumerState<ProductEditDialog> with CheckGate {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _skuCtrl;
  late final TextEditingController _barcodeCtrl;
  late final TextEditingController _brandCtrl;
  late final TextEditingController _reorderCtrl;
  late final TextEditingController _descCtrl;
  late final ProductDraft _draft;
  String? _error;
  String get _unitOfMeasure => _draft.kg ? 'kg' : 'unit';
  bool _busy = false;
  // null = nothing picked yet (preserve original); empty string = explicit
  // "clear category"; otherwise = newly picked category id.
  String? _pickedCategoryId;
  String? _pickedCategoryName;
  bool _categoryTouched = false;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _nameCtrl = TextEditingController(text: p.name);
    _skuCtrl = TextEditingController(text: p.sku);
    _barcodeCtrl = TextEditingController(text: p.barcode ?? '');
    _brandCtrl = TextEditingController(text: p.brand ?? '');
    _reorderCtrl = TextEditingController(
      text: p.reorderPoint != null ? _fmtNum(p.reorderPoint!) : '',
    );
    _descCtrl = TextEditingController(text: p.description);
    _draft = ProductDraft(
      name: _nameCtrl,
      sku: _skuCtrl,
      barcode: _barcodeCtrl,
      before: checkItemOf(p),
    );
    _pickedCategoryId = p.categoryId;
  }

  static String _fmtNum(double v) {
    if (v == v.truncateToDouble()) return v.toStringAsFixed(0);
    return v.toString();
  }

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

  bool _hasChanges() {
    final p = widget.product;
    return _nameCtrl.text.trim() != p.name ||
        _skuCtrl.text.trim() != p.sku ||
        _barcodeCtrl.text.trim() != (p.barcode ?? '') ||
        _brandCtrl.text.trim() != (p.brand ?? '') ||
        _draft.priceValue != p.price ||
        _draft.cost.dirty ||
        (double.tryParse(_reorderCtrl.text)) != p.reorderPoint ||
        _descCtrl.text.trim() != p.description ||
        _unitOfMeasure != p.unitOfMeasure ||
        _categoryTouched;
  }

  Future<void> _save() async {
    // One click, one write. The flag below is only read when this dialog
    // rebuilds, a frame later, so a double-click still reaches this
    // callback twice. Checking it here is what actually stops it.
    if (_busy) return;
    if (!_formKey.currentState!.validate()) return;
    if (!_hasChanges()) {
      Navigator.of(context).pop();
      return;
    }
    final problem = _draft.cost.problem;
    setState(() => _error = problem);
    if (problem != null || !passChecks()) return;
    setState(() => _busy = true);
    final cost = _draft.costPatch;
    final desk = ref.read(stockDeskProvider);
    final before = _draft.before!;
    try {
      await ref.read(productsRepositoryProvider).updateProduct(
            productId: widget.product.id,
            name: _nameCtrl.text.trim(),
            sku: _skuCtrl.text.trim(),
            barcode: _emptyToNull(_barcodeCtrl.text),
            brand: _emptyToNull(_brandCtrl.text),
            price: _draft.priceValue,
            costPrice: cost == null ? widget.product.costPrice : cost.cost,
            reorderPoint: double.tryParse(_reorderCtrl.text),
            description: _descCtrl.text.trim(),
            unitOfMeasure: _unitOfMeasure,
            categoryId: _categoryTouched
                ? Value(_emptyToNull(_pickedCategoryId ?? ''))
                : const Value.absent(),
            unitsPerBox: Value.absentIfNull(cost?.perCrate),
            boxCost: Value.absentIfNull(cost?.cratePrice),
          );
      if (cost?.cost == null || before.cost == cost!.cost) {
        ref.read(syncEngineProvider).drain();
      } else if (!await desk.send(widget.product.id) && mounted) {
        await costChanged(context, desk, before, cost.cost!);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        Toaster.of(context).show('Could not save the product', detail: '$e', problem: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  List<Check> get checks => _draft.checks(ref.read(stockDeskProvider));

  Future<void> _fix(CheckFix fix) async {
    if (fix.kind == FixKind.open) {
      final other = await ref.read(appDatabaseProvider).productById(fix.productId!);
      if (other == null || !mounted) return;
      final all = await ref.read(productsRepositoryProvider).watchAll().first;
      if (!mounted) return;
      final product = all.where((p) => p.id == other.id).firstOrNull;
      if (product != null) await ProductEditDialog.show(context, product);
      return;
    }
    setState(() => _draft.apply(fix));
  }

  /// The checks for some of the boxes, under those boxes.
  Widget _checksAt(Set<CheckField> at) => checkList(_fix, at: at);

  void _changed() => setState(() => _error = null);

  String? _emptyToNull(String s) => s.trim().isEmpty ? null : s.trim();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Compared with everything in the shop, so it has to be here.
    ref.watch(checkItemsProvider);
    watchChecks();
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 700),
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

  // ───────────────────────────────────────────────────────────────────
  Widget _header(ColorScheme scheme) => DialogHeader(
        title: 'Edit product',
        subtitle: widget.product.name,
        onClose: _busy ? () {} : null,
      );

  Widget _formBody(ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ─── Section 1: Identity ─────────────────────────────────────
        _sectionTitle('Identity', scheme),
        const SizedBox(height: AppTokens.s3),
        LabeledField(
          label: 'Name',
          required: true,
          child: TextFormField(
            controller: _nameCtrl,
            onChanged: (_) => setState(() {}),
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
                child: _categoryPickerField(),
              ),
            ),
          ],
        ),

        const SizedBox(height: AppTokens.s5),
        // ─── Section 2: Pricing ───────────────────────────────────────
        _sectionTitle('Cost and price', scheme),
        const SizedBox(height: AppTokens.s3),
        PastCostNotice(desk: ref.read(stockDeskProvider), productId: widget.product.id),
        DraftMoney(draft: _draft, desk: ref.read(stockDeskProvider), onChanged: _changed),
        _checksAt(const {CheckField.price}),
        ErrorLine(_error),

        const SizedBox(height: AppTokens.s5),
        // ─── Section 3: Inventory ─────────────────────────────────────
        _sectionTitle('Inventory', scheme),
        const SizedBox(height: AppTokens.s3),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: SoldBy(kg: _draft.kg, onChanged: (kg) => setState(() => _draft.kg = kg))),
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

        const SizedBox(height: AppTokens.s5),
        // ─── Section 4: Description ───────────────────────────────────
        _sectionTitle('Description', scheme),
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

  /// Visual proxy for the category picker. Looks like an input field but
  /// opens the [CategoryPickerDialog] when tapped.
  Widget _categoryPickerField() {
    return Consumer(
      builder: (context, ref, _) {
        // Resolve the name to show: the latest pick (if any), else look up
        // the original product's categoryId in the categories cache.
        final categoriesAsync = ref.watch(categoriesListProvider);
        final id = _categoryTouched
            ? _pickedCategoryId
            : widget.product.categoryId;
        String? resolvedName;
        if (_categoryTouched) {
          resolvedName = _pickedCategoryName;
        } else if (id != null && id.isNotEmpty) {
          final all = categoriesAsync.asData?.value ?? const <Category>[];
          for (final c in all) {
            if (c.id == id) {
              resolvedName = c.name;
              break;
            }
          }
        }
        final hasValue = (id != null && id.isNotEmpty);
        return PickerField(
          icon: Symbols.folder_rounded,
          hint: 'None',
          value: hasValue ? (resolvedName ?? id) : null,
          onTap: () async {
            final picked = await CategoryPickerDialog.show(
              context,
              currentId: id,
            );
            if (picked == null) return; // cancelled
            setState(() {
              _categoryTouched = true;
              _pickedCategoryId = picked.id.isEmpty ? null : picked.id;
              _pickedCategoryName = picked.id.isEmpty ? null : picked.name;
            });
          },
        );
      },
    );
  }

  Widget _sectionTitle(String text, ColorScheme scheme) => SectionLabel(text);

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
          child: _busy ? const BusyDot() : Text(saveLabel(checksWaiting, 'Save changes')),
        ),
      ],
    );
  }
}
