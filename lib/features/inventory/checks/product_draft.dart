/// The part of the add and edit product screens that can go wrong: what one
/// costs, what it sells for and how many there are. The same file in both
/// Flutter apps, and the web's `useProductForm.ts`.
library;

import 'package:flutter/material.dart';

import '../../../core/stock/cost_entry.dart';
import '../../../core/stock/product_checks.dart';
import 'cost_forms.dart';
import 'sheet_parts.dart';
import 'stock_desk.dart';

/// What is on the form, as the rules see it. The name, SKU and barcode boxes
/// belong to the screen; the money and the opening stock belong here.
class ProductDraft {
  ProductDraft({
    required this.name,
    required this.sku,
    required this.barcode,
    CheckItem? before,
  }) {
    if (before != null) load(before);
  }

  final TextEditingController name;
  final TextEditingController sku;
  final TextEditingController barcode;
  final price = TextEditingController();
  final stock = TextEditingController();
  final crates = TextEditingController();
  final loose = TextEditingController();
  CostInput cost = CostInput();

  /// The product as it is on record; null while adding a new one.
  CheckItem? before;
  String _openedPrice = '';

  /// Fills the form from a product that is already in the shop.
  void load(CheckItem item) {
    // Its boxes are still on screen until the next frame.
    final old = cost;
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    before = item;
    cost = CostInput(item);
    _openedPrice = item.price > 0 ? plainNumber(item.price) : '';
    price.text = _openedPrice;
  }

  bool get kg => cost.kg;
  set kg(bool value) => cost.kg = value;

  // A figure nobody touched goes back exactly as it came, not as rounded for
  // the box it was shown in.
  double get priceValue => before != null && price.text == _openedPrice
      ? before!.price
      : readNumber(price.text);
  double get costValue =>
      before != null && !cost.dirty ? before!.cost : cost.each;

  double get openingStock => cost.crated
      ? readNumber(crates.text) * readNumber(cost.per.text).floor() +
            readNumber(loose.text)
      : readNumber(stock.text);

  /// What to send about the cost. Nothing at all when it was not touched.
  MoneyPatch? get costPatch {
    if (before != null && !cost.dirty) return null;
    return cost.each > 0 ? cost.patch : const MoneyPatch(cost: 0);
  }

  CheckItem get item => CheckItem(
    id: before?.id ?? '',
    name: name.text,
    sku: sku.text,
    barcode: barcode.text,
    price: priceValue,
    cost: costValue,
    stock: before?.stock ?? openingStock,
    kg: kg,
    kind: before?.kind ?? ItemKind.stock,
    variantGroupId: before?.variantGroupId,
  );

  List<Check> checks(StockDesk desk) => checkProduct(
    item,
    money: desk.money,
    products: desk.items,
    before: before,
  );

  /// Puts right what a check found. False when it is for the screen to do.
  bool apply(CheckFix fix) {
    switch (fix.kind) {
      case FixKind.price:
        price.text = plainNumber(fix.value);
      case FixKind.nameToBarcode:
        barcode.text = name.text.replaceAll(RegExp(r'\s'), '');
        name.clear();
      case FixKind.stockToBarcode:
        barcode.text = stock.text.trim();
        stock.clear();
      case FixKind.clearStock:
        stock.clear();
        crates.clear();
        loose.clear();
      case FixKind.sellByWeight:
        kg = true;
      case FixKind.crate:
        cost.costWasCrate();
      default:
        return false;
    }
    return true;
  }

  void dispose() {
    cost.dispose();
    for (final c in [price, stock, crates, loose]) {
      c.dispose();
    }
  }
}

/// One at a time, or by weight.
class SoldBy extends StatelessWidget {
  const SoldBy({super.key, required this.kg, required this.onChanged});
  final bool kg;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const FieldName('How do you sell it?'),
      SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: false, label: Text('One by one')),
          ButtonSegment(value: true, label: Text('By weight (kg)')),
        ],
        selected: {kg},
        onSelectionChanged: (s) => onChanged(s.first),
      ),
    ],
  );
}

/// What one costs, then what it sells for, then what that leaves.
class DraftMoney extends StatelessWidget {
  const DraftMoney({
    super.key,
    required this.draft,
    required this.desk,
    required this.onChanged,
  });
  final ProductDraft draft;
  final StockDesk desk;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final each = draft.costValue, price = draft.priceValue;
    final one = draft.kg ? '1 kg' : 'ONE';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CostFields(
          input: draft.cost,
          money: desk.money,
          symbol: desk.currencySymbol,
          onChanged: onChanged,
        ),
        // Kitchen stock is bought and never sold on its own.
        if (draft.before?.kind != ItemKind.ingredient) ...[
          const SizedBox(height: 14),
          NumberBox(
            key: const ValueKey('sell-price'),
            label: 'You sell $one for',
            controller: draft.price,
            symbol: desk.currencySymbol,
            onChanged: onChanged,
          ),
          if (each > 0 && price > each)
            Hint('You make ${desk.money(price - each)} on each.'),
        ],
      ],
    );
  }
}

/// How many there are the day a product is added, counted the way it is bought.
class OpeningStock extends StatelessWidget {
  const OpeningStock({super.key, required this.draft, required this.onChanged});
  final ProductDraft draft;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    if (!draft.cost.crated) {
      return NumberBox(
        key: const ValueKey('opening-stock'),
        label: draft.kg
            ? 'How many kg do you have now?'
            : 'How many do you have now?',
        controller: draft.stock,
        hint: '0',
        decimals: 2,
        onChanged: onChanged,
      );
    }
    final per = readNumber(draft.cost.per.text).floor();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: NumberBox(
                key: const ValueKey('opening-crates'),
                label: 'Full crates',
                controller: draft.crates,
                hint: '0',
                decimals: 0,
                onChanged: onChanged,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: NumberBox(
                key: const ValueKey('opening-loose'),
                label: 'Loose ones',
                controller: draft.loose,
                hint: '0',
                decimals: 0,
                onChanged: onChanged,
              ),
            ),
          ],
        ),
        Hint(
          per > 1
              ? 'That is ${countText(draft.openingStock)} in stock.'
              : 'Say how many are in one crate above, and they are counted '
                    'for you.',
        ),
      ],
    );
  }
}
