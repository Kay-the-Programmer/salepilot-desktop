/// Just the digits of a phone number.
String phoneDigits(String? value) => (value ?? '').replaceAll(RegExp(r'\D'), '');

/// The part of a number that identifies the person, for comparing two numbers
/// that were written differently.
///
/// 0977 123456 and +260 977 123456 are one phone, and a shop will write a
/// regular's number both ways within the same week. The country code and the
/// trunk "0" are the whole difference, so the comparison is on the last nine
/// digits. Mirrors the web till and the match the server makes when a sale
/// lands, so no two of them disagree about whether two numbers are the same
/// person.
String phoneKey(String? value) {
  final digits = phoneDigits(value);
  return digits.length > 9 ? digits.substring(digits.length - 9) : digits;
}

/// Are these two numbers the same person's? Blank and too-short never match.
bool samePhone(String? a, String? b) {
  final key = phoneKey(a);
  return key.length >= 7 && key == phoneKey(b);
}

/// The number on a member's card, or null when [code] is not a card.
///
/// The QR on a membership card holds `SPM1:` and the member's number. Blank
/// when it is a card but the number on it cannot be a phone number. Case is
/// ignored because a scanner types with whatever Caps Lock says.
String? memberCardNumber(String code) {
  const prefix = 'SPM1:';
  final trimmed = code.trim();
  if (!trimmed.toUpperCase().startsWith(prefix)) return null;
  final digits = phoneDigits(trimmed.substring(prefix.length));
  return digits.length >= 7 ? digits : '';
}
