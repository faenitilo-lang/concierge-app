// Lost property (`report_lost_item`, `my_lost_items`, `lost_items_for_me`, `answer_lost_item`, `admin_lost_items`,
// `admin_close_lost_item`). The database decides who may report, answer and close, and what each side sees; these
// only read the answers and check a form before it is sent, in the database's words.

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;

/// The same limit as the database.
const lostTextMax = 300;

/// What is wrong with a report before it is sent; null when it may be sent.
String? lostReportProblem(String description) {
  final t = description.trim();
  if (t.length < 3) return 'Say what you left, and where if you know.';
  if (t.length > lostTextMax) return 'The description can be up to 300 characters.';
  return null;
}

/// What is wrong with a chauffeur's answer before it is sent; null when it may be sent.
String? lostAnswerProblem(bool? found, String note) {
  if (found == null) return 'Say whether you found it.';
  if (found && note.trim().isEmpty) return 'Say where it is now, so the desk can arrange the return.';
  if (note.trim().length > lostTextMax) return 'The note can be up to 300 characters.';
  return null;
}

/// What is wrong with the desk closing a report before it is sent; null when it may be sent.
String? lostCloseProblem(LostItem item, bool returned, String note) {
  if (returned && item.status != LostStatus.found) return 'Only something the chauffeur found can be marked returned.';
  if (note.trim().length < 3) return 'Say what happened, for the customer.';
  if (note.trim().length > lostTextMax) return 'The note can be up to 300 characters.';
  return null;
}

enum LostStatus {
  reported('reported', 'Asked the chauffeur'),
  found('found', 'Found'),
  notFound('not_found', 'Not found'),
  returned('returned', 'Returned'),
  closed('closed', 'Closed');

  const LostStatus(this.db, this.label);
  final String db, label;

  static LostStatus? fromDb(Object? v) => [for (final s in values) if (s.db == v) s].firstOrNull;
}

/// A report of something left in the car, as one side sees it. Only the desk gets the names and phone numbers.
class LostItem {
  const LostItem({required this.id, required this.rideId, required this.description, required this.status,
      required this.reportedAt, required this.pickupAt, required this.pickup, this.dropoff, this.chauffeurNote,
      this.deskNote, this.answeredAt, this.closedAt, this.chauffeurName, this.customerFirstName, this.customerName,
      this.customerEmail, this.customerPhone, this.chauffeurPhone});
  final String id, rideId, description, pickup;
  final LostStatus status;
  final DateTime reportedAt, pickupAt;
  final DateTime? answeredAt, closedAt;
  final String? dropoff, chauffeurNote, deskNote, chauffeurName, customerFirstName, customerName, customerEmail,
      customerPhone, chauffeurPhone;

  bool get open => closedAt == null;
  String get title => dropoff == null ? pickup : '$pickup → $dropoff';

  /// What the customer reads under their report.
  String get customerSentence => switch (status) {
        LostStatus.reported => 'We asked ${chauffeurName ?? 'your chauffeur'} to look. Their answer shows here.',
        LostStatus.found => 'Found${chauffeurNote == null ? '' : ': $chauffeurNote'}. The desk will arrange the '
            'return with you.',
        LostStatus.notFound => 'Not found in the car. The desk will follow up.',
        LostStatus.returned => 'Returned${deskNote == null ? '.' : ': $deskNote'}',
        LostStatus.closed => 'Closed${deskNote == null ? '.' : ': $deskNote'}',
      };

  /// The same report once the desk closed it, or the chauffeur answered (as the database answers).
  LostItem copyWith({LostStatus? status, String? chauffeurNote, String? deskNote, DateTime? answeredAt,
          DateTime? closedAt, bool clearChauffeurNote = false}) =>
      LostItem(id: id, rideId: rideId, description: description, status: status ?? this.status,
          reportedAt: reportedAt, pickupAt: pickupAt, pickup: pickup, dropoff: dropoff,
          chauffeurNote: clearChauffeurNote ? null : chauffeurNote ?? this.chauffeurNote,
          deskNote: deskNote ?? this.deskNote, answeredAt: answeredAt ?? this.answeredAt,
          closedAt: closedAt ?? this.closedAt, chauffeurName: chauffeurName, customerFirstName: customerFirstName,
          customerName: customerName, customerEmail: customerEmail, customerPhone: customerPhone,
          chauffeurPhone: chauffeurPhone);

  static LostItem? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), ride = _str(j['ride_id']), text = _str(j['description']);
    final status = LostStatus.fromDb(j['status']), at = _time(j['reported_at']), pickupAt = _time(j['pickup_at']);
    final pickup = _str(j['pickup']);
    if (id == null || ride == null || text == null || status == null || at == null || pickupAt == null ||
        pickup == null) {
      return null;
    }
    return LostItem(id: id, rideId: ride, description: text, status: status, reportedAt: at, pickupAt: pickupAt,
        pickup: pickup, dropoff: _str(j['dropoff']), chauffeurNote: _str(j['chauffeur_note']),
        deskNote: _str(j['desk_note']), answeredAt: _time(j['answered_at']), closedAt: _time(j['closed_at']),
        chauffeurName: _str(j['chauffeur_name']), customerFirstName: _str(j['customer_first_name']),
        customerName: _str(j['customer_name']), customerEmail: _str(j['customer_email']),
        customerPhone: _str(j['customer_phone']), chauffeurPhone: _str(j['chauffeur_phone']));
  }

  /// Rows that cannot be trusted are left out.
  static List<LostItem> listFrom(Object? j) => [for (final x in (j is List ? j : const [])) ?LostItem.fromJson(x)];
}
