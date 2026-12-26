/// What a quantity of one product costs in a shop that sells wholesale.
///
/// A faithful port of `s-back/src/services/wholesale-pricing.ts` and
/// `salepilot/utils/wholesalePricing.ts`, which are the same file. Kept
/// byte-for-byte identical in the phone app
/// (`salepilot_mobile_v2/lib/core/pricing/wholesale_pricing.dart`) and the
/// Windows till (`salepilot-desktop/lib/core/pricing/wholesale_pricing.dart`). The till
/// quotes a price before the server sees the sale, and the server uses the
/// same rule to decide whether a line was sold below what the catalogue
/// offers, so if these drift an honest sale is refused at the counter.
///
/// Stock and sale lines are always counted in UNITS. A carton is a way of
/// asking for 24 of them, not a second kind of stock.
///
///  1. The unit price is the shelf price, or the wholesale price when the
///     customer is marked as a wholesale buyer.
///  2. A quantity break lowers the unit price once enough units are bought.
///     It is open to every customer: buying twelve is what earns it.
///  3. Full packs are charged at the pack price, largest pack first, and what
///     is left over at the unit price.
///
/// Nothing here ever RAISES a price: a pack or break that works out dearer
/// than buying singly is ignored.
library;

import 'dart:convert';

class PriceTier {
  const PriceTier(this.minQty, this.price);

  final double minQty;
  final double price;
}

class SellPack {
  const SellPack({
    required this.name,
    required this.units,
    required this.price,
    this.barcode,
  });

  /// What the shop calls it: Carton, Dozen, Bale.
  final String name;

  /// Units in one.
  final double units;

  /// Selling price of one whole pack.
  final double price;

  /// The pack's own barcode, when it carries one.
  final String? barcode;
}

class LinePrice {
  const LinePrice({
    required this.unitPrice,
    required this.total,
    this.soldAs,
    this.reason,
  });

  /// Price of one unit, averaged over the line. Up to 6 decimals.
  final double unitPrice;

  /// What the line comes to, in money.
  final double total;

  /// "3 × Carton (24) + 5", when packs were used.
  final String? soldAs;

  /// Why the line is not at the shelf price: wholesale, break or pack.
  final String? reason;
}

const maxTiers = 5;
const maxPacks = 4;
const _epsilon = 2.220446049250313e-16;

double _num(Object? v) {
  if (v is num) return v.isFinite ? v.toDouble() : 0;
  final n = double.tryParse('${v ?? ''}'.trim());
  return n != null && n.isFinite ? n : 0;
}

double _round2(double n) => ((n + _epsilon) * 100).roundToDouble() / 100;
double _round3(double n) => ((n + _epsilon) * 1000).roundToDouble() / 1000;
double _round6(double n) => (n * 1e6).roundToDouble() / 1e6;

List<Map> _list(Object? raw) {
  if (raw is String) {
    try {
      raw = jsonDecode(raw);
    } catch (_) {
      return const [];
    }
  }
  return raw is List ? raw.whereType<Map>().toList() : const [];
}

/// Usable quantity breaks, smallest quantity first. Half-filled rows are
/// dropped.
List<PriceTier> cleanTiers(Object? raw) {
  final seen = <double>{};
  final tiers =
      _list(raw)
          .map((t) => PriceTier(_round3(_num(t['minQty'])), _round2(_num(t['price']))))
          .where((t) => t.minQty > 1 && t.price > 0)
          .toList()
        ..sort((a, b) => a.minQty.compareTo(b.minQty));
  return tiers.where((t) => seen.add(t.minQty)).take(maxTiers).toList();
}

/// Usable packs, largest first. Half-filled rows are dropped.
List<SellPack> cleanPacks(Object? raw) {
  final seen = <double>{};
  final packs =
      _list(raw)
          .map((p) {
            var name = '${p['name'] ?? ''}'.trim();
            if (name.length > 30) name = name.substring(0, 30);
            var code = '${p['barcode'] ?? ''}'.trim();
            if (code.length > 64) code = code.substring(0, 64);
            return SellPack(
              name: name.isEmpty ? 'Pack' : name,
              units: _round3(_num(p['units'])),
              price: _round2(_num(p['price'])),
              barcode: code.isEmpty ? null : code,
            );
          })
          .where((p) => p.units > 1 && p.price > 0)
          .toList()
        ..sort((a, b) => b.units.compareTo(a.units));
  return packs.where((p) => seen.add(p.units)).take(maxPacks).toList();
}

String _qty(double v) =>
    v == v.roundToDouble() ? v.toInt().toString() : v.toString();

LinePrice priceLine(
  Object? shelfPrice, {
  Object? wholesalePrice,
  Object? priceTiers,
  Object? sellPacks,
  required Object? quantity,
  required bool wholesaleCustomer,
}) {
  final shelf = _num(shelfPrice) < 0 ? 0.0 : _num(shelfPrice);
  final qty = _num(quantity) < 0 ? 0.0 : _num(quantity);
  var unit = shelf;
  String? reason;

  final wholesale = _num(wholesalePrice);
  if (wholesaleCustomer && wholesale > 0 && wholesale < unit) {
    unit = wholesale;
    reason = 'wholesale';
  }

  for (final t in cleanTiers(priceTiers)) {
    if (qty + 1e-9 >= t.minQty && t.price < unit) {
      unit = t.price;
      reason = 'break';
    }
  }

  var left = qty;
  var total = 0.0;
  final parts = <String>[];
  for (final p in cleanPacks(sellPacks)) {
    final count = ((left + 1e-9) / p.units).floor();
    if (count < 1 || p.price >= unit * p.units - 1e-9) continue;
    total += count * p.price;
    left = _round3(left - count * p.units);
    parts.add('$count × ${p.name} (${_qty(p.units)})');
  }
  if (parts.isEmpty) {
    return LinePrice(unitPrice: unit, total: _round2(unit * qty), reason: reason);
  }

  if (left > 0) parts.add(_qty(left));
  total = _round2(total + left * unit);
  return LinePrice(
    unitPrice: _round6(total / qty),
    total: total,
    soldAs: parts.join(' + '),
    reason: 'pack',
  );
}
