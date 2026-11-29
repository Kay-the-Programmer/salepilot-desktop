import '../../data/models/product.dart';

/// Resolves a scanned code to a product, tolerant of the real-world quirks of
/// keyboard-wedge scanners:
/// 1. exact barcode match, then exact SKU match;
/// 2. case-insensitive barcode/SKU match (Code 39/128 can carry letters, and
///    scanners or imports may differ in case);
/// 3. numeric match ignoring leading zeros (a scanner in EAN-13 mode prepends
///    a 0 to UPC-A codes; imports sometimes strip it — both directions match).
Product? findProductForCode(String code, List<Product> products) {
  if (code.isEmpty) return null;
  final active = products.where((p) => p.isActive);

  for (final p in active) {
    if (p.barcode == code || p.sku == code) return p;
  }

  final lower = code.toLowerCase();
  for (final p in active) {
    if ((p.barcode?.toLowerCase() == lower) || p.sku.toLowerCase() == lower) {
      return p;
    }
  }

  final numeric = _numericKey(code);
  if (numeric != null) {
    for (final p in active) {
      final stored = p.barcode == null ? null : _numericKey(p.barcode!);
      if (stored != null && stored == numeric) return p;
    }
  }
  return null;
}

/// Digits-only codes (≥ 6 digits, so short SKUs can't cross-match) keyed with
/// leading zeros stripped.
String? _numericKey(String s) {
  if (s.length < 6 || !RegExp(r'^\d+$').hasMatch(s)) return null;
  final stripped = s.replaceFirst(RegExp(r'^0+'), '');
  return stripped.isEmpty ? '0' : stripped;
}
