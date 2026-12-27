/// Catching stock mistakes while they are being typed.
///
/// A port of the web's `utils/productChecks.ts`, and the same file in both
/// Flutter apps: the same numbers must get the same answer wherever they are
/// typed. Fixed rules only, no guessing.
///
///   stop  cannot be right, or the server would refuse it. Must be changed.
///   ask   probably a slip. Saves only once somebody says it is right.
///   tip   worth knowing. Never in the way.
library;

import '../money.dart';
import 'cost_entry.dart';

enum ItemKind {
  stock,
  madeToOrder,
  ingredient,
  room;

  /// The kind the server names, or the older flag for a row without one.
  static ItemKind of(String? kind, {required bool trackStock}) =>
      switch (kind) {
        'stock' => stock,
        'made_to_order' => madeToOrder,
        'ingredient' => ingredient,
        'room' => room,
        _ => trackStock ? stock : madeToOrder,
      };
}

/// A product, as far as these rules care. Each app has its own Product class
/// and makes one of these from it.
class CheckItem {
  const CheckItem({
    this.id = '',
    required this.name,
    this.sku = '',
    this.barcode = '',
    this.price = 0,
    this.cost = 0,
    this.stock = 0,
    this.kg = false,
    this.kind = ItemKind.stock,
    this.archived = false,
    this.variantGroupId,
    this.perCrate = 0,
    this.cratePrice = 0,
    this.categoryId,
    this.threshold = 5,
  });

  /// Empty for a product not saved yet.
  final String id;
  final String name;
  final String sku;
  final String barcode;
  final double price;
  final double cost;
  final double stock;
  final bool kg;
  final ItemKind kind;
  final bool archived;

  /// Sizes and colours of one thing share this, and may share a name.
  final String? variantGroupId;
  final double perCrate;
  final double cratePrice;
  final String? categoryId;

  /// The level this product is reordered at (`thresholdFor`).
  final double threshold;

  bool get counted => kind == ItemKind.stock || kind == ItemKind.ingredient;

  CheckItem copyWith({
    double? price,
    double? cost,
    double? stock,
    double? perCrate,
    double? cratePrice,
    bool? archived,
  }) => CheckItem(
    id: id,
    name: name,
    sku: sku,
    barcode: barcode,
    price: price ?? this.price,
    cost: cost ?? this.cost,
    stock: stock ?? this.stock,
    kg: kg,
    kind: kind,
    archived: archived ?? this.archived,
    variantGroupId: variantGroupId,
    perCrate: perCrate ?? this.perCrate,
    cratePrice: cratePrice ?? this.cratePrice,
    categoryId: categoryId,
    threshold: threshold,
  );
}

enum CheckLevel { stop, ask, tip }

/// Which part of the screen a check belongs beside.
enum CheckField { name, barcode, sku, price, stock }

enum FixKind {
  /// Use [CheckFix.value] as the price.
  price,
  nameToBarcode,
  stockToBarcode,
  clearStock,
  sellByWeight,

  /// The cost typed was for a whole crate.
  crate,

  /// The product already exists: [CheckFix.productId].
  open,
  quantity,
  crates,
  countInstead,
  deliveryInstead,

  /// Not part of that purchase order.
  unlink,

  /// Open the cost editor.
  cost,
}

class CheckFix {
  const CheckFix(this.label, this.kind, {this.value = 0, this.productId});
  final String label;
  final FixKind kind;
  final double value;
  final String? productId;
}

class Check {
  const Check({
    required this.key,
    required this.id,
    required this.level,
    required this.field,
    required this.text,
    this.fixes = const [],
  });

  /// The rule plus the numbers it looked at, so changing a number asks again.
  final String key;
  final String id;
  final CheckLevel level;
  final CheckField field;
  final String text;
  final List<CheckFix> fixes;

  Check as({CheckLevel? level, List<CheckFix>? fixes}) => Check(
    key: key,
    id: id,
    level: level ?? this.level,
    field: field,
    text: text,
    fixes: fixes ?? this.fixes,
  );
}

typedef Money = String Function(num amount);

bool _same(num a, num b) => (a - b).abs() < 0.005;
String _digits(String v) => v.replaceAll(RegExp(r'\s'), '');

/// 1,250 and 1.5: a count as the web writes it.
String countText(num value, {bool kg = false}) {
  final v = kg ? round2(value) : value.roundToDouble();
  final parts = plainNumber(v.abs()).split('.');
  final whole = parts.first.replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]},',
  );
  return '${v < 0 ? '-' : ''}$whole${parts.length > 1 ? '.${parts[1]}' : ''}'
      '${kg ? ' kg' : ''}';
}

/// Whole numbers for goods sold one at a time, two decimals for kg.
double roundCount(num value, {required bool kg}) =>
    kg ? round2(value) : value.roundToDouble();

/// Selling for this many times the cost is usually a zero too many.
const _tooManyTimes = 10;

/// A price that moves this many times over in one edit is worth a second look.
const _bigJump = 3;
const _thinMargin = 0.05;

/// Nobody has this many of one thing; it is a barcode in the wrong box.
const _notACount = 100000;

// ------------------------------------------------------------ the same item?

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', //
  'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', //
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ñ': 'n', //
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', //
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y', //
};
final _accented = RegExp('[${_accents.keys.join()}]');
final _marks = RegExp('[\u0300-\u036f]');
// "500 ml" and "500ml" are the same size; "1.5l" is not "15l".
final _unitGap = RegExp(r'(\d)\s+(ml|cl|l|ltr|g|kg|mg|cm|mm|m|pcs|pk)\b');
final _decimal = RegExp(r'(\d)[.,](\d)');
final _between = RegExp(r'[^\p{L}\p{N}_]+', unicode: true);

List<String> _tokens(String name) => name
    .toLowerCase()
    .replaceAllMapped(_accented, (m) => _accents[m[0]]!)
    .replaceAll(_marks, '')
    .replaceAllMapped(_unitGap, (m) => '${m[1]}${m[2]}')
    .replaceAllMapped(_decimal, (m) => '${m[1]}_${m[2]}')
    .split(_between)
    .where((t) => t.isNotEmpty)
    .toList();

/// Two names with the same key are the same product, whatever the word order.
String nameKey(String name) => (_tokens(name)..sort()).join(' ');

bool _oneLetterApart(String a, String b) {
  if ((a.length - b.length).abs() > 1 || a == b) return false;
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  if (a.length == b.length) return a.substring(i + 1) == b.substring(i + 1);
  final short = a.length < b.length ? a : b;
  final long = a.length < b.length ? b : a;
  return short.substring(i) == long.substring(i + 1);
}

enum NameMatch { same, close }

/// `same` for the same words, `close` for one long word a single letter off.
NameMatch? compareNames(String a, String b) {
  final ta = _tokens(a), tb = _tokens(b);
  if (ta.isEmpty || tb.isEmpty) return null;
  if (ta.join() == tb.join() || nameKey(a) == nameKey(b)) return NameMatch.same;
  if (ta.length != tb.length) return null;
  final off = [
    for (var i = 0; i < ta.length; i++)
      if (ta[i] != tb[i]) i,
  ];
  if (off.length != 1) return null;
  final x = ta[off.single], y = tb[off.single];
  // Only long words with no digits: "M" and "L", "300ml" and "500ml" are real
  // differences.
  bool longWord(String t) => t.length >= 5 && !t.contains(RegExp(r'\d'));
  return longWord(x) && longWord(y) && _oneLetterApart(x, y)
      ? NameMatch.close
      : null;
}

bool sameFamily(CheckItem a, CheckItem b) =>
    (a.variantGroupId ?? '').isNotEmpty && a.variantGroupId == b.variantGroupId;

// -------------------------------------------------------- price against cost

/// Is this price sensible for this cost, and for what it was before?
///
/// [before] given means an edit: something already on record and not touched
/// is a tip, because the person came to change something else.
List<Check> checkPrice(CheckItem p, Money money, [CheckItem? before]) {
  if (p.kind == ItemKind.ingredient) return const [];
  final price = p.price, cost = p.cost;
  final priceMoved = before == null || !_same(price, before.price);
  final costMoved = before == null || !_same(cost, before.cost);
  final level = priceMoved || costMoved ? CheckLevel.ask : CheckLevel.tip;
  final each = p.kg ? 'kg' : 'one';
  Check make(
    String id,
    CheckLevel level,
    String text, [
    List<CheckFix> fixes = const [],
  ]) => Check(
    key: '$id:$price:$cost',
    id: id,
    level: level,
    field: CheckField.price,
    text: text,
    fixes: fixes,
  );

  if (price < 0 || cost < 0) {
    return [
      make(
        'negative',
        CheckLevel.stop,
        'A price or a cost cannot be below zero.',
      ),
    ];
  }
  if (costsTooMuch(cost, price)) {
    return [
      make(
        'loss',
        level,
        'You pay ${money(cost)} for $each and sell it for ${money(price)}. '
            'You would lose ${money(cost - price)} every time.',
        [
          if (p.counted && !p.kg)
            CheckFix('${money(cost)} is for a whole crate', FixKind.crate),
        ],
      ),
    ];
  }
  // A plate or a cocktail can honestly sell for many times its ingredients.
  if (p.counted && cost > 0 && price >= cost * _tooManyTimes) {
    final less = round2(price / 10);
    return [
      make(
        'extra-zero',
        level,
        '${money(price)} is ${(price / cost).round()} times what you pay '
            '(${money(cost)}). Is there an extra zero?',
        [
          if (less > cost)
            CheckFix('Make it ${money(less)}', FixKind.price, value: less),
        ],
      ),
    ];
  }

  final out = <Check>[];
  // Getting here means the new figures make sense together. If the old ones
  // did not, the big change is the correction, and asking about it is noise.
  if (before != null) {
    final oldPrice = before.price, oldCost = before.cost;
    final correcting =
        costsTooMuch(oldCost, oldPrice) ||
        (p.counted && oldCost > 0 && oldPrice >= oldCost * _tooManyTimes);
    bool jump(double from, double to) =>
        from > 0 && to > 0 && (to >= from * _bigJump || to <= from / _bigJump);
    if (!correcting && priceMoved && jump(oldPrice, price)) {
      out.add(
        make(
          'price-jump',
          CheckLevel.ask,
          'The price goes from ${money(oldPrice)} to ${money(price)}. '
              'That is a big change.',
          [CheckFix('Keep ${money(oldPrice)}', FixKind.price, value: oldPrice)],
        ),
      );
    } else if (!correcting && costMoved && jump(oldCost, cost)) {
      out.add(
        make(
          'cost-jump',
          CheckLevel.ask,
          'The cost goes from ${money(oldCost)} to ${money(cost)}. '
              'Is that the cost of ONE?',
        ),
      );
    }
  }
  if (price > 0 && cost > 0 && (price - cost) / price < _thinMargin) {
    out.add(
      make(
        'thin',
        CheckLevel.tip,
        price - cost < 0.005
            ? 'You sell it for what you paid, so you make nothing on it.'
            : 'You make only ${money(price - cost)} on each.',
      ),
    );
  }
  if (p.counted && price > 0 && cost <= 0) {
    out.add(
      make(
        'no-cost',
        CheckLevel.tip,
        'Without a cost, your reports cannot tell you the profit on this.',
      ),
    );
  }
  if (price <= 0) {
    out.add(
      make(
        'no-price',
        CheckLevel.tip,
        'No selling price yet, so it stays off the till until you add one.',
      ),
    );
  }
  return out;
}

// --------------------------------------------------------- the whole product

/// Everything worth saying about a product before it is saved, in screen
/// order. [products] is everything already in the shop, archived included.
List<Check> checkProduct(
  CheckItem p, {
  required Money money,
  required List<CheckItem> products,
  CheckItem? before,
}) {
  final out = <Check>[];
  final isNew = before == null;
  final name = p.name.trim();
  final barcode = _digits(p.barcode);
  final sku = p.sku.trim();
  final others = products.where((o) => o.id != before?.id).toList();
  List<CheckFix> openFix(CheckItem o) => [
    CheckFix(
      isNew && !o.archived && o.counted
          ? 'Add stock to that one'
          : 'Open that one',
      FixKind.open,
      productId: o.id,
    ),
  ];
  String archived(CheckItem o) => o.archived ? ' (archived)' : '';

  if (RegExp(r'^\d{8,14}$').hasMatch(_digits(name))) {
    out.add(
      Check(
        key: 'name-is-barcode:$name',
        id: 'name-is-barcode',
        level: CheckLevel.ask,
        field: CheckField.name,
        text: 'The name is only numbers. Is it the barcode?',
        fixes: [
          if (barcode.isEmpty)
            const CheckFix('Move it to the barcode', FixKind.nameToBarcode),
        ],
      ),
    );
  }

  final barcodeTwin = barcode.isEmpty
      ? null
      : others.where((o) => _digits(o.barcode) == barcode).firstOrNull;
  if (barcodeTwin != null) {
    out.add(
      Check(
        key: 'barcode-taken:$barcode',
        id: 'barcode-taken',
        level: CheckLevel.stop,
        field: CheckField.barcode,
        text:
            'This barcode is already on “${barcodeTwin.name}”'
            '${archived(barcodeTwin)}.',
        fixes: openFix(barcodeTwin),
      ),
    );
  } else if (name.isNotEmpty && (isNew || name != before.name.trim())) {
    // Asked when the name is new; an old pair is on the list's "need a look".
    final live = others.where((o) => !sameFamily(o, p)).toList();
    final twin = live
        .where((o) => compareNames(o.name, name) == NameMatch.same)
        .firstOrNull;
    final close = twin != null
        ? null
        : live
              .where((o) => compareNames(o.name, name) == NameMatch.close)
              .firstOrNull;
    if (twin != null) {
      out.add(
        Check(
          key: 'same-name:${nameKey(name)}',
          id: 'same-name',
          level: CheckLevel.ask,
          field: CheckField.name,
          text:
              'You already have “${twin.name}”${archived(twin)}. '
              'Two of the same item split your stock count.',
          fixes: openFix(twin),
        ),
      );
    } else if (close != null) {
      out.add(
        Check(
          key: 'close-name:${nameKey(name)}',
          id: 'close-name',
          level: CheckLevel.tip,
          field: CheckField.name,
          text:
              'You also have “${close.name}”${archived(close)}. '
              'Is it the same thing?',
          fixes: openFix(close),
        ),
      );
    }
  }

  final skuTwin = sku.isEmpty
      ? null
      : others
            .where((o) => o.sku.trim().toLowerCase() == sku.toLowerCase())
            .firstOrNull;
  if (skuTwin != null) {
    out.add(
      Check(
        key: 'sku-taken:$sku',
        id: 'sku-taken',
        level: CheckLevel.stop,
        field: CheckField.sku,
        text:
            '“${skuTwin.name}” already uses the SKU $sku. '
            'Each product needs its own.',
      ),
    );
  }

  out.addAll(checkPrice(p, money, before));

  // Opening stock is typed once; after that it moves through the stock sheet.
  if (isNew && p.counted) {
    final check = _checkOpeningCount(p.stock, p.kg, barcode);
    if (check != null) out.add(check);
  }
  return out;
}

Check? _checkOpeningCount(double stock, bool kg, String barcode) {
  Check make(
    String id,
    CheckLevel level,
    String text, [
    List<CheckFix> fixes = const [],
  ]) => Check(
    key: '$id:$stock',
    id: id,
    level: level,
    field: CheckField.stock,
    text: text,
    fixes: fixes,
  );
  if (stock < 0) {
    return make(
      'stock-negative',
      CheckLevel.stop,
      'You cannot have less than none in stock.',
    );
  }
  final typed = plainNumber(stock);
  if (stock >= _notACount || (barcode.length >= 4 && typed == barcode)) {
    return make(
      'stock-barcode',
      CheckLevel.ask,
      '${countText(stock, kg: kg)} in stock? '
          'That looks like a barcode in the wrong box.',
      [
        barcode.isEmpty && typed.length >= 8
            ? const CheckFix('Move it to the barcode', FixKind.stockToBarcode)
            : const CheckFix('Clear it', FixKind.clearStock),
      ],
    );
  }
  if (!kg && stock != stock.roundToDouble()) {
    return make(
      'stock-fraction',
      CheckLevel.stop,
      'You sell this one at a time, so you cannot have $typed.',
      const [CheckFix('I sell it by weight (kg)', FixKind.sellByWeight)],
    );
  }
  return null;
}

// ------------------------------------------------------------- moving stock

/// What happened to the stock. The answer decides the sign, so nobody has to.
enum StockDirection { inward, outward, count }

/// The words the server and the books know each reason by. Goods are booked
/// as bought only for this exact text.
const reasonDelivery = 'Receiving Stock';
const reasonReturn = 'Return';
const reasonDamaged = 'Damaged Goods';
const reasonTheft = 'Theft';
const reasonOwnUse = 'Personal Use';
const reasonCount = 'Stock Count';
const reasonOther = 'Other';

const stockReasons = <StockDirection, List<({String value, String label})>>{
  StockDirection.inward: [
    (value: reasonDelivery, label: 'Delivery'),
    (value: reasonReturn, label: 'Customer return'),
    (value: reasonOther, label: 'Something else'),
  ],
  StockDirection.outward: [
    (value: reasonDamaged, label: 'Damaged or expired'),
    (value: reasonTheft, label: 'Stolen or missing'),
    (value: reasonOwnUse, label: 'Own use'),
    (value: reasonOther, label: 'Something else'),
  ],
  StockDirection.count: [],
};

/// What the stock will read after a movement, by the server's arithmetic.
/// [quantity] is null when nothing has been typed yet, which is NOT a typed
/// zero: counting zero on the shelf sets the stock to zero.
double stockAfter({
  required double current,
  required double? quantity,
  required StockDirection direction,
  required bool kg,
}) {
  if (quantity == null) return roundCount(current, kg: kg);
  final next = switch (direction) {
    StockDirection.count => quantity,
    StockDirection.inward => current + quantity,
    StockDirection.outward => current - quantity,
  };
  final rounded = roundCount(next, kg: kg);
  return rounded < 0 ? 0 : rounded;
}

/// [quantity] is always positive, in units (or kg). [outstanding] is what is
/// left to come on the purchase order this delivery is booked against.
List<Check> checkStockMove({
  required CheckItem item,
  required StockDirection direction,
  required String reason,
  required double quantity,
  required Money money,
  bool byCrate = false,
  double? outstanding,
}) {
  final kg = item.kg, have = item.stock, cost = item.cost;
  String show(num n) => countText(n, kg: kg);
  Check make(
    String id,
    CheckLevel level,
    String text, [
    List<CheckFix> fixes = const [],
  ]) => Check(
    key: '$id:${direction.name}:$quantity',
    id: id,
    level: level,
    field: CheckField.stock,
    text: text,
    fixes: fixes,
  );

  if (quantity >= _notACount) {
    return [
      make(
        'move-barcode',
        CheckLevel.ask,
        '${show(quantity)}? That looks like a barcode in the wrong box.',
      ),
    ];
  }

  if (direction == StockDirection.outward) {
    if (quantity <= have) return const [];
    return [
      make(
        'more-than-have',
        CheckLevel.stop,
        have > 0
            ? 'You only have ${show(have)}, so you cannot take out ${show(quantity)}.'
            : 'The app says you have none left, so there is nothing to take out.',
        [
          if (have > 0)
            CheckFix(
              'Take out all ${show(have)}',
              FixKind.quantity,
              value: have,
            ),
          const CheckFix('The number is wrong: count it', FixKind.countInstead),
        ],
      ),
    ];
  }

  if (direction == StockDirection.count) {
    final gap = round2(quantity - have);
    final least = kg ? 5.0 : 10.0;
    final big = gap.abs() >= (have * 0.5 > least ? have * 0.5 : least);
    if (gap < 0) {
      // A kitchen count always comes out lower: that is what was cooked.
      if (item.kind == ItemKind.ingredient || !(big || quantity == 0)) {
        return const [];
      }
      final worth = cost > 0 ? ', worth ${money(-gap * cost)}' : '';
      return [
        make(
          'count-drop',
          CheckLevel.ask,
          'That says ${show(-gap)} are missing$worth. '
              'Count again if you are not sure.',
        ),
      ];
    }
    if (gap > 0) {
      return [
        make(
          'count-rise',
          big ? CheckLevel.ask : CheckLevel.tip,
          'That is ${show(gap)} more than the app has. If a delivery came in, '
              'record that instead so your costs stay right.',
          const [CheckFix('It was a delivery', FixKind.deliveryInstead)],
        ),
      ];
    }
    return const [];
  }

  if (outstanding != null && quantity > outstanding) {
    // The server adds only what is still to come; the rest would vanish
    // quietly.
    return [
      make(
        'over-order',
        CheckLevel.stop,
        'Only ${show(outstanding)} are left to come on this order. '
            'The rest would not be added.',
        [
          CheckFix(
            'Receive ${show(outstanding)}',
            FixKind.quantity,
            value: outstanding,
          ),
          const CheckFix('Not from this order', FixKind.unlink),
        ],
      ),
    ];
  }

  final out = <Check>[];
  if (reason == reasonDelivery) {
    final per = item.perCrate.floor();
    final usual = [
      have,
      item.threshold * 4,
      50.0,
    ].reduce((a, b) => a > b ? a : b);
    if (quantity > usual * 10) {
      out.add(
        make(
          'huge-delivery',
          CheckLevel.ask,
          '${show(quantity)} is far more than you usually hold. '
              'Is there an extra zero?',
          [
            if (quantity % 10 == 0)
              CheckFix(
                'Make it ${show(quantity / 10)}',
                FixKind.quantity,
                value: quantity / 10,
              ),
          ],
        ),
      );
    } else if (!byCrate && !kg && per > 1 && quantity > 0 && quantity < per) {
      final crates = '${show(quantity)} crate${quantity == 1 ? '' : 's'}';
      out.add(
        make(
          'maybe-cartons',
          CheckLevel.tip,
          'You buy this $per to a crate. Did you mean $crates?',
          [
            CheckFix(
              '$crates = ${show(quantity * per)}',
              FixKind.crates,
              value: quantity,
            ),
          ],
        ),
      );
    }
    if (cost <= 0) {
      out.add(
        make(
          'move-no-cost',
          CheckLevel.tip,
          'This product has no cost, so your profit will look too high.',
          const [CheckFix('Add what it costs', FixKind.cost)],
        ),
      );
    }
  }
  if (reason == reasonReturn) {
    out.add(
      make(
        'return-twice',
        CheckLevel.tip,
        'A refund at the till already puts the item back. '
            'Use this only if you did not refund it there.',
      ),
    );
  }
  return out;
}

// ------------------------------------------------- what is already recorded

/// Worst first: the first ones lose money today.
enum IssueId {
  loss(
    'sold at a loss',
    'You lose money every time this sells. Usually the cost of a whole crate '
        'was typed as the cost of one.',
  ),
  extraZero(
    'price looks too high',
    'Check the price before a customer is charged it.',
  ),
  duplicate(
    'entered twice',
    'Sales and stock are being split between the two. If they are the same '
        'item, keep one.',
  ),
  negative(
    'below zero',
    'More was sold than was ever recorded coming in. Count what is on the '
        'shelf.',
  ),
  noPrice('no selling price', 'It stays off the till until it has a price.'),
  noCost(
    'no cost',
    'Until it has one, your reports count the whole price as profit.',
  );

  const IssueId(this.label, this.advice);
  final String label;

  /// What the problem does to the shop, and so what to do about it.
  final String advice;
}

enum IssueFix { price, cost, duplicate, count }

class ProductIssue {
  const ProductIssue(this.id, this.productId, this.fix, {this.dismissKey});
  final IssueId id;
  final String productId;
  final IssueFix fix;

  /// Set when somebody may fairly say "that is right".
  final String? dismissKey;

  /// One problem on one product, for remembering that it was skipped.
  String get key => '$productId:${id.name}';
}

/// Marks these exact figures as looked at and right; change one and it is
/// asked again.
String okKey(IssueId id, CheckItem p) => id == IssueId.duplicate
    ? 'duplicate:${p.id}:${nameKey(p.name)}'
    : '${id.name}:${p.id}:${p.price}:${p.cost}';

/// The order to go through them: the one that was tapped, then worst first,
/// with what was skipped last time at the end. Of two that share a name only
/// one is listed, since settling it settles both.
List<String> fixQueue(
  Map<String, ProductIssue> issues, {
  String? startAt,
  Set<String> later = const {},
}) {
  int rank(ProductIssue i) => i.productId == startAt
      ? -1
      : i.id.index + (later.contains(i.key) ? 100 : 0);
  final all = issues.values.toList();
  // List.sort may swap equals, so where each one was settles a tie.
  final order = List.generate(all.length, (i) => i)
    ..sort((a, b) {
      final by = rank(all[a]).compareTo(rank(all[b]));
      return by != 0 ? by : a.compareTo(b);
    });
  final seen = <String>{};
  return [
    for (final i in order)
      if (all[i].id != IssueId.duplicate ||
          seen.add(all[i].dismissKey!.split(':').skip(2).join(':')))
        all[i].productId,
  ];
}

/// The other product with the same name, when there is one.
CheckItem? twinOf(CheckItem p, List<CheckItem> products) {
  final key = nameKey(p.name);
  return products
      .where(
        (o) =>
            o.id != p.id &&
            !o.archived &&
            !sameFamily(o, p) &&
            nameKey(o.name) == key,
      )
      .firstOrNull;
}

/// The one thing most worth fixing on each product that needs it.
Map<String, ProductIssue> productIssues(
  List<CheckItem> products,
  Money money, [
  Set<String> dismissed = const {},
]) {
  final live = products
      .where((p) => !p.archived && p.kind != ItemKind.room)
      .toList();
  final keys = {for (final p in live) p.id: nameKey(p.name)};
  final byName = <String, List<CheckItem>>{};
  for (final p in live) {
    final key = keys[p.id]!;
    if (key.isNotEmpty) byName.putIfAbsent(key, () => []).add(p);
  }
  final issues = <String, ProductIssue>{};
  for (final p in live) {
    final found = {for (final c in checkPrice(p, money, p)) c.id};
    final twin = (byName[keys[p.id]] ?? const <CheckItem>[]).any(
      (o) => o.id != p.id && !sameFamily(o, p),
    );
    final candidates = [
      if (found.contains('loss'))
        ProductIssue(
          IssueId.loss,
          p.id,
          IssueFix.price,
          dismissKey: okKey(IssueId.loss, p),
        ),
      if (found.contains('extra-zero'))
        ProductIssue(
          IssueId.extraZero,
          p.id,
          IssueFix.price,
          dismissKey: okKey(IssueId.extraZero, p),
        ),
      if (twin)
        ProductIssue(
          IssueId.duplicate,
          p.id,
          IssueFix.duplicate,
          dismissKey: okKey(IssueId.duplicate, p),
        ),
      if (p.counted && p.stock < 0)
        ProductIssue(IssueId.negative, p.id, IssueFix.count),
      if (found.contains('no-price'))
        ProductIssue(IssueId.noPrice, p.id, IssueFix.price),
      if (found.contains('no-cost'))
        ProductIssue(IssueId.noCost, p.id, IssueFix.cost),
    ];
    final first = candidates
        .where((c) => !dismissed.contains(c.dismissKey))
        .firstOrNull;
    if (first != null) issues[p.id] = first;
  }
  return issues;
}
