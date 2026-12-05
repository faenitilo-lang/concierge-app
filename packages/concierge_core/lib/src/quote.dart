import 'money.dart';

/// One line of a price, as the database's `quote_ride` returns it.
class FareLine {
  const FareLine(this.label, this.amountMinor, this.kind);
  final String label;
  final Minor amountMinor;

  /// service, extra, fee, discount, tax
  final String kind;

  static FareLine? fromJson(Object? j) {
    if (j is! Map) return null;
    final label = j['label'], amount = j['amount_minor'], kind = j['kind'];
    if (label is! String || amount is! int || kind is! String) return null;
    return FareLine(label, amount, kind);
  }
}

/// The price of a ride before it is booked, worked out by the database. The app never adds anything up itself
/// except to check the lines agree with the total (a reply that does not add up is not shown).
class Quote {
  const Quote({required this.lines, required this.subtotal, required this.tax, required this.total, required this.km,
      required this.minutes, required this.cancelFeeMinor, required this.freeCancelMinutes, required this.pickupAt,
      required this.errors});
  final List<FareLine> lines;
  final Minor subtotal, tax, total;
  final double km;
  final int minutes;
  final Minor cancelFeeMinor;
  final int freeCancelMinutes;
  final DateTime? pickupAt;

  /// Sentences that stop the booking (shown as they are).
  final List<String> errors;

  bool get bookable => errors.isEmpty;

  /// `null` if the reply is malformed or its lines do not add up to its total.
  static Quote? fromJson(Object? j) {
    if (j is! Map) return null;
    final rawLines = j['lines'];
    if (rawLines is! List) return null;
    final lines = <FareLine>[];
    for (final l in rawLines) {
      final f = FareLine.fromJson(l);
      if (f == null) return null;
      lines.add(f);
    }
    final subtotal = j['subtotal_minor'], tax = j['tax_minor'], total = j['total_minor'];
    if (subtotal is! int || tax is! int || total is! int) return null;
    if (lines.fold<int>(0, (s, l) => s + l.amountMinor) != total || subtotal + tax != total) return null;
    final at = j['pickup_at'];
    return Quote(
      lines: lines,
      subtotal: subtotal,
      tax: tax,
      total: total,
      km: (j['km'] as num?)?.toDouble() ?? 0,
      minutes: (j['minutes'] as num?)?.toInt() ?? 0,
      cancelFeeMinor: (j['cancel_fee_minor'] as num?)?.toInt() ?? 0,
      freeCancelMinutes: (j['free_cancel_minutes'] as num?)?.toInt() ?? 0,
      pickupAt: at is String ? DateTime.tryParse(at)?.toUtc() : null,
      errors: [for (final e in (j['errors'] as List?) ?? const []) if (e is String) e],
    );
  }
}
