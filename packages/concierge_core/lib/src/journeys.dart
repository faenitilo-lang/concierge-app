import 'addons.dart';
import 'booking_check.dart';
import 'category.dart';
import 'money.dart';
import 'quote.dart';
import 'rides.dart';
import 'toronto_time.dart';

/// Bespoke journeys and business accounts, read from the database's answers. Tolerant like the other readers: a
/// row that cannot be trusted is dropped.

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _int(Object? v) => v is int ? v : (v is num && v == v.roundToDouble() ? v.toInt() : null);
DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;
DateTime? _date(Object? v) {
  if (v is! String) return null;
  final d = DateTime.tryParse(v);
  return d == null ? null : DateTime.utc(d.year, d.month, d.day);
}

List<T> _list<T>(Object? v, T? Function(Object?) read) => [for (final x in (v is List ? v : const [])) ?read(x)];

enum Occasion {
  airport('airport', 'Airport meet and greet'),
  wedding('wedding', 'Wedding'),
  corporate('corporate', 'Corporate event'),
  group('group', 'Group travel'),
  tour('tour', 'Tour or day out'),
  other('other', 'Something else');

  const Occasion(this.db, this.label);
  final String db, label;
  static Occasion? fromDb(Object? v) {
    for (final o in values) {
      if (o.db == v) return o;
    }
    return null;
  }
}

enum JourneyStatus {
  requested('requested', 'Waiting for a quote'),
  quoted('quoted', 'Quote ready'),
  booked('booked', 'Booked'),
  completed('completed', 'Completed'),
  cancelled('cancelled', 'Cancelled'),
  closed('closed', 'Not available');

  const JourneyStatus(this.db, this.label);
  final String db, label;
  bool get isOpen => this == requested || this == quoted || this == booked;
  static JourneyStatus? fromDb(Object? v) {
    for (final s in values) {
      if (s.db == v) return s;
    }
    return null;
  }
}

/// open, accepted, expired (an open quote past its date), withdrawn, superseded.
class JourneyQuote {
  const JourneyQuote({
    required this.id,
    required this.category,
    required this.lines,
    required this.total,
    required this.cancelFee,
    required this.freeCancelHours,
    required this.validUntil,
    required this.status,
    this.note,
  });
  final String id;
  final Category category;
  final List<FareLine> lines;
  final Minor total, cancelFee;
  final int freeCancelHours;
  final DateTime validUntil;
  final String status;
  final String? note;

  bool get canAccept => status == 'open';

  String get cancelTerms => cancelFee == 0
      ? 'Free cancellation.'
      : 'Free cancellation until $freeCancelHours hours before the journey; after that, ${formatCad(cancelFee)}.';

  static JourneyQuote? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']),
        c = Category.fromDb(j['category'] as String?),
        total = _int(j['total_minor']),
        fee = _int(j['cancel_fee_minor']),
        hours = _int(j['free_cancel_hours']),
        until = _time(j['valid_until']),
        status = _str(j['status']);
    final lines = _list(j['lines'], FareLine.fromJson);
    if (id == null ||
        c == null ||
        total == null ||
        fee == null ||
        hours == null ||
        until == null ||
        status == null ||
        lines.isEmpty) {
      return null;
    }
    // Lines that do not add up to the total are not shown.
    if (lines.fold<int>(0, (s, l) => s + l.amountMinor) != total) return null;
    return JourneyQuote(
      id: id,
      category: c,
      lines: lines,
      total: total,
      cancelFee: fee,
      freeCancelHours: hours,
      validUntil: until,
      status: status,
      note: _str(j['note']),
    );
  }
}

class Journey {
  const Journey({
    required this.id,
    required this.occasion,
    required this.status,
    required this.pickup,
    required this.startsAt,
    required this.passengers,
    required this.bags,
    required this.vehicles,
    required this.notes,
    required this.quotes,
    this.category,
    this.dropoff,
    this.endsAt,
    this.closedNote,
    this.acceptedQuoteId,
    this.cancellationCharged,
    this.accountName,
    this.bookedBy,
    this.customerEmail,
    this.chauffeurs = const [],
  });
  final String id;
  final Occasion occasion;
  final JourneyStatus status;
  final Category? category;
  final Place pickup;
  final Place? dropoff;
  final DateTime startsAt;
  final DateTime? endsAt;
  final int passengers, bags, vehicles;
  final String notes;
  final String? closedNote, acceptedQuoteId, accountName, bookedBy, customerEmail;
  final Minor? cancellationCharged;
  final List<JourneyQuote> quotes;

  /// Who is driving: every offer and answer for the desk; only those who accepted for the customer.
  final List<JourneyDriver> chauffeurs;

  /// Cars still without a chauffeur (offered or accepted counts as taken).
  int get carsOpen => vehicles - chauffeurs.where((d) => d.status.taken).length;

  JourneyQuote? get accepted => [
    for (final q in quotes)
      if (q.id == acceptedQuoteId) q,
  ].firstOrNull;
  String get title =>
      dropoff == null ? '${occasion.label} · from ${pickup.label}' : '${pickup.label} → ${dropoff!.label}';

  static Journey? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']),
        occ = Occasion.fromDb(j['occasion']),
        st = JourneyStatus.fromDb(j['status']),
        pickup = placeFromJson(j['pickup']),
        starts = _time(j['starts_at']),
        pax = _int(j['passengers']),
        bags = _int(j['bags']),
        cars = _int(j['vehicles']),
        notes = _str(j['notes']);
    if (id == null ||
        occ == null ||
        st == null ||
        pickup == null ||
        starts == null ||
        pax == null ||
        bags == null ||
        cars == null ||
        notes == null) {
      return null;
    }
    final account = j['business_account'];
    return Journey(
      id: id,
      occasion: occ,
      status: st,
      category: Category.fromDb(j['category'] as String?),
      pickup: pickup,
      dropoff: placeFromJson(j['dropoff']),
      startsAt: starts,
      endsAt: _time(j['ends_at']),
      passengers: pax,
      bags: bags,
      vehicles: cars,
      notes: notes,
      closedNote: _str(j['closed_note']),
      acceptedQuoteId: _str(j['accepted_quote_id']),
      cancellationCharged: _int(j['cancellation_charged_minor']),
      accountName: account is Map ? _str(account['name']) : null,
      bookedBy: _str(j['booked_by']),
      customerEmail: _str(j['customer_email']),
      quotes: _list(j['quotes'], JourneyQuote.fromJson),
      chauffeurs: _list(j['chauffeurs'], JourneyDriver.fromJson),
    );
  }

  static List<Journey> listFrom(Object? rows) => _list(rows, fromJson);
}

/// What the customer fills in to ask for a quote.
class JourneyDraft {
  JourneyDraft({
    this.occasion,
    this.category,
    this.pickup,
    this.dropoff,
    this.startsAt,
    this.endsAt,
    this.passengers = 2,
    this.bags = 0,
    this.vehicles = 1,
    this.notes = '',
    this.businessAccountId,
  });
  Occasion? occasion;
  Category? category;
  Place? pickup, dropoff;
  DateTime? startsAt, endsAt;
  int passengers, bags, vehicles;
  String notes;
  String? businessAccountId;

  Map<String, Object?> toJson() => {
    'occasion': occasion?.db,
    if (category != null) 'category': category!.db,
    if (pickup != null) 'pickup': pickup!.toJson(),
    if (dropoff != null) 'dropoff': dropoff!.toJson(),
    if (startsAt != null) 'starts_at': startsAt!.toUtc().toIso8601String(),
    if (endsAt != null) 'ends_at': endsAt!.toUtc().toIso8601String(),
    'passengers': passengers,
    'bags': bags,
    'vehicles': vehicles,
    'notes': notes.trim(),
    if (businessAccountId != null) 'business_account': businessAccountId,
  };
}

const journeyNotice = Duration(hours: 24);

/// The same checks and sentences as `request_journey`, before sending (the first problem only, as the database).
String? journeyProblem(JourneyDraft d, {required DateTime now}) {
  if (d.occasion == null) return 'Choose the occasion.';
  if (d.pickup == null) return 'Choose where the journey starts.';
  final starts = d.startsAt;
  if (starts == null) return 'Choose the date and time.';
  if (starts.isBefore(now.add(journeyNotice))) {
    return 'Bespoke journeys are arranged at least 24 hours ahead. For sooner, book a ride.';
  }
  if (starts.isAfter(now.add(const Duration(days: 365)))) return 'Choose a date within the next year.';
  final ends = d.endsAt;
  if (ends != null && (!ends.isAfter(starts) || ends.isAfter(starts.add(const Duration(days: 14))))) {
    return 'The journey must end after it starts, within 14 days.';
  }
  if (d.passengers < 1 || d.passengers > 60) return 'Passengers: 1 to 60.';
  if (d.bags < 0 || d.bags > 60) return 'Bags: 0 to 60.';
  if (d.vehicles < 1 || d.vehicles > 20) return 'Cars: 1 to 20.';
  final n = d.notes.trim().length;
  if (n < 10 || n > 1000) return 'Tell us about the journey in a few words (up to 1,000 characters).';
  return null;
}

// ---------------------------------------------------------------------------------------------------------------
// Business accounts
// ---------------------------------------------------------------------------------------------------------------

enum AccountStatus {
  pending('pending', 'Waiting for the desk'),
  active('active', 'Active'),
  suspended('suspended', 'Suspended'),
  rejected('rejected', 'Not approved');

  const AccountStatus(this.db, this.label);
  final String db, label;
  static AccountStatus? fromDb(Object? v) {
    for (final s in values) {
      if (s.db == v) return s;
    }
    return null;
  }
}

/// One account this person belongs to (`my_business_accounts`).
class BusinessAccountSummary {
  const BusinessAccountSummary(this.id, this.name, this.status, this.isAdmin, {this.note});
  final String id, name;
  final AccountStatus status;
  final bool isAdmin;
  final String? note;
  bool get usable => status == AccountStatus.active;
  static BusinessAccountSummary? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), name = _str(j['name']), st = AccountStatus.fromDb(j['status']), role = _str(j['role']);
    if (id == null || name == null || st == null || (role != 'admin' && role != 'booker')) return null;
    return BusinessAccountSummary(id, name, st, role == 'admin', note: _str(j['review_note']));
  }

  static List<BusinessAccountSummary> listFrom(Object? rows) => _list(rows, fromJson);
}

class BusinessMember {
  const BusinessMember(this.userId, this.name, this.email, this.isAdmin, this.isMe);
  final String userId;
  final String? name;
  final String email;
  final bool isAdmin, isMe;
  static BusinessMember? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['user_id']), email = _str(j['email']), role = _str(j['role']);
    if (id == null || email == null || (role != 'admin' && role != 'booker')) return null;
    return BusinessMember(id, _str(j['name']), email, role == 'admin', j['is_me'] == true);
  }
}

class InvoiceLine {
  const InvoiceLine(this.label, this.amount, this.tax);
  final String label;
  final Minor amount, tax;
  static InvoiceLine? fromJson(Object? j) {
    if (j is! Map) return null;
    final l = _str(j['label']), a = _int(j['amount_minor']), t = _int(j['tax_minor']);
    if (l == null || a == null || t == null) return null;
    return InvoiceLine(l, a, t);
  }
}

class Invoice {
  const Invoice({
    required this.id,
    required this.number,
    required this.periodStart,
    required this.periodEnd,
    required this.lines,
    required this.subtotal,
    required this.tax,
    required this.total,
    required this.status,
    required this.dueOn,
    this.paidReference,
    this.voidReason,
  });
  final String id, number, status;
  final DateTime periodStart, periodEnd, dueOn;
  final List<InvoiceLine> lines;
  final Minor subtotal, tax, total;
  final String? paidReference, voidReason;

  String get statusLabel => switch (status) {
    'paid' => 'Paid',
    'void' => 'Void',
    _ => 'Due',
  };

  static Invoice? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']),
        n = _str(j['number']),
        ps = _date(j['period_start']),
        pe = _date(j['period_end']),
        sub = _int(j['subtotal_minor']),
        tax = _int(j['tax_minor']),
        total = _int(j['total_minor']),
        st = _str(j['status']),
        due = _date(j['due_on']);
    if (id == null ||
        n == null ||
        ps == null ||
        pe == null ||
        sub == null ||
        tax == null ||
        total == null ||
        st == null ||
        due == null ||
        sub + tax != total) {
      return null;
    }
    final lines = _list(j['lines'], InvoiceLine.fromJson);
    if (lines.fold<int>(0, (s, l) => s + l.amount) != sub || lines.fold<int>(0, (s, l) => s + l.tax) != tax) {
      return null;
    }
    return Invoice(
      id: id,
      number: n,
      periodStart: ps,
      periodEnd: pe,
      lines: lines,
      subtotal: sub,
      tax: tax,
      total: total,
      status: st,
      dueOn: due,
      paidReference: _str(j['paid_reference']),
      voidReason: _str(j['void_reason']),
    );
  }
}

/// A ride billed to an account, as `business_overview` lists it.
class AccountRide {
  const AccountRide(this.ride, this.bookedBy, this.invoiced);
  final RideSummary ride;
  final String? bookedBy;
  final bool invoiced;
  static AccountRide? fromJson(Object? j) {
    final r = RideSummary.fromRow(j);
    if (r == null || j is! Map) return null;
    return AccountRide(r, _str(j['booked_by']), j['invoiced'] == true);
  }
}

/// `business_overview`: what a member sees of an account.
class BusinessOverview {
  const BusinessOverview({
    required this.id,
    required this.name,
    required this.status,
    required this.isAdmin,
    required this.billingEmail,
    required this.termsDays,
    this.taxNumber,
    this.note,
    this.members = const [],
    this.rides = const [],
    this.invoices = const [],
  });
  final String id, name, billingEmail;
  final AccountStatus status;
  final bool isAdmin;
  final int termsDays;
  final String? taxNumber, note;
  final List<BusinessMember> members;
  final List<AccountRide> rides;
  final List<Invoice> invoices;

  static BusinessOverview? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']),
        name = _str(j['name']),
        st = AccountStatus.fromDb(j['status']),
        role = _str(j['role']),
        email = _str(j['billing_email']),
        terms = _int(j['payment_terms_days']);
    if (id == null || name == null || st == null || role == null || email == null || terms == null) return null;
    return BusinessOverview(
      id: id,
      name: name,
      status: st,
      isAdmin: role == 'admin',
      billingEmail: email,
      termsDays: terms,
      taxNumber: _str(j['tax_number']),
      note: _str(j['review_note']),
      members: _list(j['members'], BusinessMember.fromJson),
      rides: _list(j['rides'], AccountRide.fromJson),
      invoices: _list(j['invoices'], Invoice.fromJson),
    );
  }
}

/// The same checks and sentences as `apply_business_account`.
String? businessApplicationProblem(String name, String email, String taxNumber) {
  final n = name.trim();
  if (n.length < 2 || n.length > 120) return 'Enter the company name (2 to 120 characters).';
  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email.trim())) return 'Enter the email invoices go to.';
  if (taxNumber.trim().length > 30) return 'Check the tax number.';
  return null;
}

/// An account as the desk sees it (`admin_business_accounts`).
class DeskAccount {
  const DeskAccount({
    required this.id,
    required this.name,
    required this.status,
    required this.billingEmail,
    required this.termsDays,
    required this.members,
    required this.uninvoiced,
    required this.uninvoicedCount,
    required this.invoices,
    this.taxNumber,
    this.note,
    this.applicantName,
    this.applicantEmail,
  });
  final String id, name, billingEmail;
  final AccountStatus status;
  final int termsDays, members, uninvoicedCount;
  final Minor uninvoiced;
  final List<Invoice> invoices;
  final String? taxNumber, note, applicantName, applicantEmail;

  static DeskAccount? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']),
        name = _str(j['name']),
        st = AccountStatus.fromDb(j['status']),
        email = _str(j['billing_email']),
        terms = _int(j['payment_terms_days']),
        members = _int(j['members']),
        un = _int(j['uninvoiced_minor']),
        unc = _int(j['uninvoiced_count']);
    if (id == null ||
        name == null ||
        st == null ||
        email == null ||
        terms == null ||
        members == null ||
        un == null ||
        unc == null) {
      return null;
    }
    final a = j['applicant'];
    return DeskAccount(
      id: id,
      name: name,
      status: st,
      billingEmail: email,
      termsDays: terms,
      members: members,
      uninvoiced: un,
      uninvoicedCount: unc,
      invoices: _list(j['invoices'], Invoice.fromJson),
      taxNumber: _str(j['tax_number']),
      note: _str(j['review_note']),
      applicantName: a is Map ? _str(a['name']) : null,
      applicantEmail: a is Map ? _str(a['email']) : null,
    );
  }

  static List<DeskAccount> listFrom(Object? rows) => _list(rows, fromJson);
}

/// A line the desk types into a quote (before tax). Amounts in cents.
class QuoteLineDraft {
  QuoteLineDraft([this.label = '', this.amount]);
  String label;
  Minor? amount;
}

/// The desk's quote form, checked with the database's sentences before sending.
String? deskQuoteProblem({
  required Category? category,
  required List<QuoteLineDraft> lines,
  required int? validDays,
  required Minor? cancelFee,
  required int? freeCancelHours,
  required int taxBps,
}) {
  if (category == null) return 'Choose the car class.';
  if (lines.isEmpty || lines.length > 12) return 'Add 1 to 12 lines.';
  for (final l in lines) {
    final a = l.amount;
    if (l.label.trim().isEmpty || l.label.trim().length > 120 || a == null || a < 0 || a > 100000000) {
      return 'Each line needs a description and an amount.';
    }
  }
  final sub = lines.fold<int>(0, (s, l) => s + l.amount!);
  if (sub <= 0) return 'The quote must be more than \$0.';
  if (validDays == null || validDays < 1 || validDays > 30) return 'A quote is valid for 1 to 30 days.';
  if (cancelFee == null || cancelFee < 0 || cancelFee > sub + taxOn(sub, taxBps)) {
    return 'The cancellation fee must be between \$0 and the quote\'s total.';
  }
  if (freeCancelHours == null || freeCancelHours < 0 || freeCancelHours > 720) {
    return 'Free cancellation: 0 to 720 hours before the journey.';
  }
  return null;
}

/// What the desk's quote form sends to `admin_quote_journey` (the server adds the tax line). Check it with
/// [deskQuoteProblem] first.
Map<String, Object?> deskQuoteJson({
  required Category category,
  required List<QuoteLineDraft> lines,
  required int validDays,
  required Minor cancelFee,
  required int freeCancelHours,
  String note = '',
}) => {
  'category': category.db,
  'lines': [
    for (final l in lines) {'label': l.label.trim(), 'amount_minor': l.amount},
  ],
  'valid_days': validDays,
  'cancel_fee_minor': cancelFee,
  'free_cancel_hours': freeCancelHours,
  if (note.trim().isNotEmpty) 'note': note.trim(),
};

/// "Black GMC Yukon · ABCD123" from the database's car object, or null.
String? carText(Object? v) {
  if (v is! Map) return null;
  final t = [
    [_str(v['colour']), _str(v['make']), _str(v['model'])].whereType<String>().join(' '),
    ?_str(v['plate']),
  ].where((x) => x.isNotEmpty).join(' · ');
  return t.isEmpty ? null : t;
}

/// Where a chauffeur stands on a journey.
enum CrewStatus {
  offered('offered', 'Asked, no answer yet'),
  accepted('accepted', 'Accepted'),
  declined('declined', 'Declined'),
  withdrawn('withdrawn', 'Taken back');

  const CrewStatus(this.db, this.label);
  final String db, label;

  /// Holds one of the journey's cars.
  bool get taken => this == offered || this == accepted;
  static CrewStatus? fromDb(Object? v) => values.where((x) => x.db == v).firstOrNull;
}

/// A chauffeur on a journey (`chauffeurs` in a journey's answer). The id is only given to the desk.
class JourneyDriver {
  const JourneyDriver({required this.name, required this.status, this.id, this.car, this.declineReason});
  final String? id;
  final String name;
  final CrewStatus status;
  final String? car, declineReason;

  static JourneyDriver? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = _str(j['name']), st = CrewStatus.fromDb(j['status']);
    if (name == null || st == null) return null;
    return JourneyDriver(id: _str(j['id']), name: name, status: st, car: carText(j['car']),
        declineReason: _str(j['decline_reason']));
  }
}

/// A chauffeur the desk may give a journey to (`admin_journey_candidates`), by name.
class JourneyCandidate {
  const JourneyCandidate({required this.chauffeurId, required this.name, required this.car, required this.available,
      required this.pending, required this.declined});
  final String chauffeurId, name, car;

  /// Said they work at the journey's start; has it now; declined it earlier.
  final bool available, pending, declined;

  String get facts => [
        car,
        if (available) 'works then',
        if (pending) 'has it now',
        if (declined) 'declined earlier',
      ].join(' · ');

  static JourneyCandidate? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['chauffeur_id']), name = _str(j['display_name']), car = carText(j['vehicle']);
    if (id == null || name == null || car == null) return null;
    return JourneyCandidate(chauffeurId: id, name: name, car: car, available: j['available'] == true,
        pending: j['pending'] == true, declined: j['declined'] == true);
  }

  static List<JourneyCandidate> listFrom(Object? rows) => _list(rows, fromJson);
}

/// A journey as the chauffeur asked to drive it sees it (`my_journey_offers`).
class JourneyOffer {
  const JourneyOffer({
    required this.id,
    required this.status,
    required this.occasion,
    required this.pickup,
    required this.startsAt,
    required this.passengers,
    required this.bags,
    required this.vehicles,
    required this.notes,
    this.category,
    this.dropoff,
    this.endsAt,
    this.customerFirstName,
    this.car,
    this.crew = const [],
    this.withdrawnReason,
  });
  final String id;
  final CrewStatus status;
  final Occasion occasion;
  final Category? category;
  final Place pickup;
  final Place? dropoff;
  final DateTime startsAt;
  final DateTime? endsAt;
  final int passengers, bags, vehicles;
  final String notes;
  final String? customerFirstName, car, withdrawnReason;

  /// The other chauffeurs who accepted.
  final List<String> crew;

  String get title =>
      dropoff == null ? '${occasion.label} · from ${pickup.label}' : '${pickup.label} → ${dropoff!.label}';

  /// When it runs; a journey with no end given is kept free for four hours.
  String get when => endsAt == null
      ? '${TorontoTime.format(startsAt)} · no end time given (four hours are kept free)'
      : windowText(startsAt, endsAt!);

  /// Who and what: "8 passengers · 2 bags · Black SUV · 2 cars".
  String get party => [
        '$passengers passenger${passengers == 1 ? '' : 's'}',
        '$bags bag${bags == 1 ? '' : 's'}',
        ?category?.label,
        if (vehicles > 1) '$vehicles cars',
      ].join(' · ');

  static JourneyOffer? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']),
        st = CrewStatus.fromDb(j['status']),
        occ = Occasion.fromDb(j['occasion']),
        pickup = placeFromJson(j['pickup']),
        starts = _time(j['starts_at']),
        pax = _int(j['passengers']),
        bags = _int(j['bags']),
        cars = _int(j['vehicles']),
        notes = _str(j['notes']);
    if (id == null || st == null || occ == null || pickup == null || starts == null || pax == null || bags == null ||
        cars == null || notes == null) {
      return null;
    }
    return JourneyOffer(
      id: id,
      status: st,
      occasion: occ,
      category: Category.fromDb(j['category'] as String?),
      pickup: pickup,
      dropoff: placeFromJson(j['dropoff']),
      startsAt: starts,
      endsAt: _time(j['ends_at']),
      passengers: pax,
      bags: bags,
      vehicles: cars,
      notes: notes,
      customerFirstName: _str(j['customer_first_name']),
      car: carText(j['car']),
      crew: [for (final x in (j['crew'] is List ? j['crew'] as List : const [])) ?_str(x)],
      withdrawnReason: _str(j['withdrawn_reason']),
    );
  }

  static List<JourneyOffer> listFrom(Object? rows) => _list(rows, fromJson);
}
