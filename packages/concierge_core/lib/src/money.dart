/// Money is always whole cents (CAD). Never floating point.
typedef Minor = int;

/// "CA$1,234.50". `null` means unknown and is never shown as $0.
String formatCad(Minor? minor, {String unknown = 'Request a quote', bool dropZeroCents = false}) {
  if (minor == null) return unknown;
  final neg = minor < 0;
  final abs = minor.abs();
  final dollars = abs ~/ 100;
  final cents = abs % 100;
  final whole = dollars.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  final body = dropZeroCents && cents == 0 ? whole : '$whole.${cents.toString().padLeft(2, '0')}';
  return '${neg ? '-' : ''}CA\$$body';
}

/// Parses a typed amount such as "1,234.50" or "CA$80" into cents; `null` for anything that is not a
/// non-negative amount with at most two decimals.
Minor? parseMinor(String text) {
  final t = text.replaceAll(RegExp(r'[\s,$]'), '').replaceFirst(RegExp(r'^CA', caseSensitive: false), '');
  if (!RegExp(r'^\d+(\.\d{0,2})?$').hasMatch(t)) return null;
  final parts = t.split('.');
  final frac = parts.length > 1 ? parts[1] : '';
  return int.parse(parts[0]) * 100 + int.parse('${frac}00'.substring(0, 2));
}

/// Tax on an amount in basis points (1300 = 13%), rounded half up to the cent. Same rule as the database.
Minor taxOn(Minor amount, int rateBps) => (amount * rateBps + 5000) ~/ 10000;
