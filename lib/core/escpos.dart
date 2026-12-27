import 'dart:typed_data';

/// ESC/POS — the command language every thermal receipt printer speaks.
///
/// Deliberately a mirror of the web till's `utils/escpos.ts`: the two clients
/// print the same receipt for the same sale, and a customer handed one must not
/// be able to tell which till produced it. Keep the two in step.
///
/// A micro-printer is not a page printer. It takes a byte stream of text
/// interleaved with control codes and prints it a line at a time, then cuts.
/// Rendering a page and sending it through a driver works, but it is slow,
/// needs the vendor driver installed, and can never cut the paper or kick the
/// cash drawer — those are commands, not pixels.
const int _esc = 0x1b;
const int _gs = 0x1d;
const int _lf = 0x0a;

/// Characters that fit across one line, by roll width, at Font A (12 dots).
const Map<int, int> escPosColumns = {58: 32, 80: 48};

enum EscPosAlign { left, center, right }

/// Barcode geometry, in printer dots.
///
/// A 58mm roll gives 384 dots across. A CODE128 symbol costs 11 modules per
/// character plus 35 for the start, checksum and stop, so a ten-character code
/// is 145 modules — 290 dots at two dots per module, which clears the narrow
/// roll with room to spare. Three dots per module, the printer's own default,
/// would overrun it and print a symbol no scanner can read.
const int _barcodeHeightDots = 64;
const int _barcodeModuleWidth = 2;

/// `GS k`'s length byte is one octet, and it counts the code-set selector.
const int _code128MaxBytes = 255;

/// Accumulates an ESC/POS byte stream.
class EscPosBuilder {
  EscPosBuilder([this.columns = 48]);

  final int columns;
  final List<int> _bytes = [];

  /// Reset the printer to a known state — always the first thing sent.
  EscPosBuilder init() {
    _bytes.addAll([_esc, 0x40]);
    // Code page 0 (PC437) — the most universally supported page; anything
    // fancier risks a printer that silently ignores the selection.
    _bytes.addAll([_esc, 0x74, 0x00]);
    return this;
  }

  EscPosBuilder align(EscPosAlign mode) {
    _bytes.addAll([_esc, 0x61, mode.index]);
    return this;
  }

  EscPosBuilder bold(bool on) {
    _bytes.addAll([_esc, 0x45, on ? 1 : 0]);
    return this;
  }

  /// Double width and height, used for the store name and the total.
  EscPosBuilder size(bool double) {
    _bytes.addAll([_gs, 0x21, double ? 0x11 : 0x00]);
    return this;
  }

  EscPosBuilder text(String value) {
    _bytes.addAll(encodeEscPos(value));
    return this;
  }

  EscPosBuilder line([String value = '']) => text(value).feed(1);

  EscPosBuilder feed([int lines = 1]) {
    for (var i = 0; i < lines; i++) {
      _bytes.add(_lf);
    }
    return this;
  }

  /// A full-width horizontal rule.
  EscPosBuilder rule([String char = '-']) => line(char * columns);

  /// A label on the left and a value hard against the right margin — the shape
  /// every money line on a receipt takes. Padding comes from the roll's column
  /// count, which is why the width setting has to be right.
  EscPosBuilder columnsRow(String left, String right) {
    // No room beside a label: the value goes under it, whole.
    if (right.length >= columns) {
      line(left);
      for (final part in wrapEscPos(right, columns)) {
        line(part);
      }
      return this;
    }
    final maxLeft = columns - right.length - 1;
    final l = maxLeft <= 0
        ? ''
        : (left.length > maxLeft ? left.substring(0, maxLeft) : left);
    final gap = (columns - l.length - right.length).clamp(1, columns);
    return line('$l${' ' * gap}$right');
  }

  /// Cut the paper. Fed first because the blade sits above the print head — a
  /// cut without the feed slices through the last lines of the receipt.
  EscPosBuilder cut() {
    feed(4);
    _bytes.addAll([_gs, 0x56, 0x42, 0x00]);
    return this;
  }

  /// Pulse the cash drawer wired to the printer's RJ11 port. Drawers are driven
  /// by the printer, not the computer, which is why this belongs in the receipt
  /// stream at all.
  EscPosBuilder openDrawer() {
    _bytes.addAll([_esc, 0x70, 0x00, 0x19, 0xfa]);
    return this;
  }

  /// A CODE128 barcode carrying the sale's receipt code.
  ///
  /// This is what makes a paper receipt usable at the counter: a return or a
  /// query is looked up by passing it under the scanner rather than reading a
  /// code off a thermal print and typing it back in.
  ///
  /// The human-readable number is printed by the printer itself, beneath the
  /// bars, from the same data — so the digits on the paper cannot drift out of
  /// step with what the bars encode.
  EscPosBuilder barcode(String value) {
    final data = code128Data(value);
    if (data.isEmpty) return this; // nothing encodable; skip rather than emit a broken symbol
    _bytes.addAll([_gs, 0x68, _barcodeHeightDots]); // GS h — height
    _bytes.addAll([_gs, 0x77, _barcodeModuleWidth]); // GS w — module width
    _bytes.addAll([_gs, 0x48, 0x02]); // GS H — print the number below the bars
    _bytes.addAll([_gs, 0x66, 0x00]); // GS f — that number in Font A
    // GS k 73 n d1..dn — CODE128 in the length-prefixed form. The older
    // NUL-terminated form has no CODE128 at all.
    _bytes.addAll([_gs, 0x6b, 73, data.length, ...data]);
    return this;
  }

  /// A QR symbol (GS ( k, model 2) — the ZRA verification link. Mirrors the
  /// web builder byte for byte. ASCII only; skipped if empty or too long.
  EscPosBuilder qr(String value) {
    final data = value.codeUnits.where((c) => c >= 0x20 && c < 0x7f).toList();
    if (data.isEmpty || data.length > 700) return this;
    final len = data.length + 3;
    _bytes.addAll([_gs, 0x28, 0x6b, 4, 0, 0x31, 0x41, 0x32, 0x00]);
    _bytes.addAll([_gs, 0x28, 0x6b, 3, 0, 0x31, 0x43, 0x05]);
    _bytes.addAll([_gs, 0x28, 0x6b, 3, 0, 0x31, 0x45, 0x31]);
    _bytes.addAll([_gs, 0x28, 0x6b, len & 0xff, len >> 8, 0x31, 0x50, 0x30, ...data]);
    _bytes.addAll([_gs, 0x28, 0x6b, 3, 0, 0x31, 0x51, 0x30]);
    return this;
  }

  Uint8List build() => Uint8List.fromList(_bytes);
}

/// A CODE128 payload, ready for `GS k`.
///
/// Prefixed with `{B` to select code set B, which covers printable ASCII — the
/// set that can carry the letters, digits and hyphen a receipt code is made of.
/// Without a selector the printer picks its own set and rejects anything the
/// set cannot represent, printing nothing at all.
List<int> code128Data(String value) {
  final out = <int>[0x7b, 0x42]; // '{' 'B'
  for (final char in value.split('')) {
    final code = char.codeUnitAt(0);
    // Outside code set B the printer aborts the whole symbol, so anything
    // unrepresentable is dropped rather than allowed to void the barcode.
    if (code < 0x20 || code > 0x7e) continue;
    // '{' introduces a set selector, so a literal one is doubled.
    if (char == '{') {
      out.addAll([0x7b, 0x7b]);
    } else {
      out.add(code);
    }
    if (out.length >= _code128MaxBytes) break;
  }
  return out.length > 2 ? out : const [];
}

/// Punctuation that arrives from pasted text and has no glyph on the printer.
const Map<String, String> _transliterate = {
  '‘': "'", '’': "'", '‚': ',', '‛': "'",
  '“': '"', '”': '"', '„': '"',
  '–': '-', '—': '-', '−': '-',
  '…': '...',
  ' ': ' ', ' ': ' ', ' ': ' ', ' ': ' ',
  '·': '.', '•': '*',
  '×': 'x',
};

/// Fold text into the printer's single-byte code page.
///
/// Currency symbols and typographic punctuation are the realistic hazards: a
/// product name pasted from Word with curly quotes would otherwise print as
/// garbage. Anything without an equivalent is dropped rather than printed as a
/// different character than the screen showed.
List<int> encodeEscPos(String value) {
  final out = <int>[];
  for (final rune in value.runes) {
    final char = String.fromCharCode(rune);
    final mapped = _transliterate[char] ?? char;
    for (final unit in mapped.codeUnits) {
      if (unit >= 0x20 && unit <= 0x7e) {
        out.add(unit);
      } else if (unit == 0x0a) {
        out.add(_lf);
      }
    }
  }
  return out;
}

/// Wrap a long product name onto the roll rather than letting it truncate.
List<String> wrapEscPos(String value, int columns) {
  final words = value.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return [''];
  final lines = <String>[];
  var current = '';
  for (var word in words) {
    if (current.isNotEmpty) {
      if (current.length + 1 + word.length <= columns) {
        current = '$current $word';
        continue;
      }
      lines.add(current);
    }
    // Broken over as many lines as it takes: what was past the edge used to be
    // dropped, and a ZRA signature is one long word.
    while (word.length > columns) {
      lines.add(word.substring(0, columns));
      word = word.substring(columns);
    }
    current = word;
  }
  if (current.isNotEmpty) lines.add(current);
  return lines;
}
