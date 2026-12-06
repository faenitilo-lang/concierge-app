import 'package:intl/intl.dart';

import 'addons.dart' show windowText;
import 'journeys.dart' show QuoteLineDraft;
import 'money.dart';
import 'quote.dart';
import 'toronto_time.dart';

/// Travel: places hosted by partners (villas, private residences, yachts) and hotels and flights arranged by the
/// desk. Read from `browse_stays`, `stay_listing`, `quote_stay`, `my_stays`, `my_host_desk`, `my_travel` and the
/// desk's functions; tolerant like the other readers (a row that cannot be trusted is dropped). The database decides
/// prices, dates and who may do what.

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _int(Object? v) => v is int ? v : (v is num && v == v.roundToDouble() ? v.toInt() : null);
DateTime? _at(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;
List<String> _strings(Object? v) => [for (final x in (v is List ? v : const [])) if (x is String && x.isNotEmpty) x];
List<T> _list<T>(Object? v, T? Function(Object?) read) => [for (final x in (v is List ? v : const [])) ?read(x)];

/// A date (no time) from "2026-12-18": midnight UTC, used only as a calendar day.
DateTime? _day(Object? v) {
  if (v is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) return null;
  final d = DateTime.tryParse('${v}T00:00:00Z');
  // "2026-02-30" would roll over into March: refused.
  return d == null || dayIso(d) != v ? null : d;
}

/// "2026-12-18": a calendar day as the database takes it.
String dayIso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// "Fri, Dec 18".
String dayText(DateTime d) => DateFormat('EEE, MMM d').format(DateTime.utc(d.year, d.month, d.day));

/// The number of nights between two calendar days.
int nightsBetween(DateTime checkIn, DateTime checkOut) =>
    DateTime.utc(checkOut.year, checkOut.month, checkOut.day)
        .difference(DateTime.utc(checkIn.year, checkIn.month, checkIn.day))
        .inDays;

String _plural(int n, String one) => n == 1 ? '1 $one' : '$n ${one}s';

enum ListingKind {
  villa('villa', 'Villa', 'night', 'Cleaning'),
  residence('residence', 'Private residence', 'night', 'Cleaning'),
  yacht('yacht', 'Yacht', 'hour', 'Crew and fuel');

  const ListingKind(this.db, this.label, this.unit, this.feeLabel);
  final String db, label, unit, feeLabel;

  /// Booked by the hour from a start time (a yacht), not by the night.
  bool get isCharter => unit == 'hour';

  /// "a night" / "an hour".
  String get perUnit => unit == 'hour' ? 'an hour' : 'a night';

  static ListingKind? fromDb(Object? v) {
    for (final k in values) {
      if (k.db == v) return k;
    }
    return null;
  }
}

enum StayStatus {
  requested('requested', 'Waiting for the host', 'New request'),
  accepted('accepted', 'Confirmed', 'Accepted'),
  declined('declined', 'Declined', 'Declined'),
  cancelled('cancelled', 'Cancelled', 'Cancelled'),
  expired('expired', 'No answer in time', 'Expired'),
  completed('completed', 'Completed', 'Completed');

  const StayStatus(this.db, this.label, this.hostLabel);
  final String db, label, hostLabel;
  bool get isOpen => this == requested || this == accepted;
  static StayStatus? fromDb(Object? v) {
    for (final s in values) {
      if (s.db == v) return s;
    }
    return null;
  }
}

/// Days taken off sale (by the host, or by a booking when a guest looks): first to last, both included.
class DayRange {
  const DayRange({required this.firstDay, required this.lastDay, this.id, this.note});
  final String? id, note;
  final DateTime firstDay, lastDay;

  /// "Fri, Dec 18" or "Fri, Dec 18 to Mon, Dec 21".
  String get text => firstDay == lastDay ? dayText(firstDay) : '${dayText(firstDay)} to ${dayText(lastDay)}';

  bool contains(DateTime day) {
    final d = DateTime.utc(day.year, day.month, day.day);
    return !d.isBefore(firstDay) && !d.isAfter(lastDay);
  }

  static DayRange? fromJson(Object? j) {
    if (j is! Map) return null;
    final f = _day(j['first_day']), l = _day(j['last_day']);
    if (f == null || l == null || l.isBefore(f)) return null;
    return DayRange(firstDay: f, lastDay: l, id: _str(j['id']), note: _str(j['note']));
  }
}

/// A place, as a guest, its host or the desk sees it.
class Listing {
  const Listing({required this.id, required this.kind, required this.title, required this.area,
      required this.maxGuests, required this.bedrooms, required this.priceMinor, required this.feeMinor,
      required this.minUnits, required this.noticeHours, required this.freeCancelDays, required this.lateCancelPercent,
      required this.cancelTerms, this.description = '', this.hostName, this.address, this.active = true,
      this.hiddenByDesk = false, this.hiddenNote, this.missing = const [], this.blocks = const [],
      this.takenDays = const [], this.takenTimes = const [], this.hostEmail, this.openBookings = 0});
  final String id, title, area, description, cancelTerms;
  final ListingKind kind;
  final int maxGuests, bedrooms, minUnits, noticeHours, freeCancelDays, lateCancelPercent, openBookings;
  final Minor priceMinor, feeMinor;
  final String? hostName, address, hiddenNote, hostEmail;
  final bool active, hiddenByDesk;
  final List<String> missing;

  /// The host's own blocks (host side), and what is taken (guest side).
  final List<DayRange> blocks, takenDays;
  final List<(DateTime, DateTime)> takenTimes;

  /// "CA$800.00 a night"
  String get priceText => '${formatCad(priceMinor)} ${kind.perUnit}';

  /// "Up to 8 guests · 4 bedrooms · 2 nights or more"
  String get summary {
    final rooms = kind.isCharter ? _plural(bedrooms, 'cabin') : _plural(bedrooms, 'bedroom');
    final least = kind.isCharter ? '${_plural(minUnits, 'hour')} or more' : '${_plural(minUnits, 'night')} or more';
    return 'Up to ${_plural(maxGuests, 'guest')} · $rooms · $least';
  }

  /// Seen by guests now: switched on, not hidden by the desk, nothing missing.
  bool get live => active && !hiddenByDesk && missing.isEmpty;

  /// Where it stands for the host, in a sentence.
  String get standing {
    if (hiddenByDesk) return 'Hidden by the desk: ${hiddenNote ?? ''}';
    if (!active) return 'Switched off: guests do not see it.';
    if (missing.isNotEmpty) return 'Not shown yet: ${missing.join(', ')} needed.';
    return 'Shown to guests.';
  }

  /// A night (or a whole day for a yacht) that cannot be asked for.
  bool isTaken(DateTime day) => [...takenDays, ...blocks].any((r) => r.contains(day));

  static Listing? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), kind = ListingKind.fromDb(j['kind']), title = _str(j['title']), area = _str(j['area']);
    final guests = _int(j['max_guests']), beds = _int(j['bedrooms']), price = _int(j['price_minor']);
    final fee = _int(j['fee_minor']), least = _int(j['min_units']), notice = _int(j['notice_hours']);
    final days = _int(j['free_cancel_days']), pct = _int(j['late_cancel_percent']);
    if (id == null || kind == null || title == null || area == null || guests == null || guests < 1 || beds == null ||
        price == null || price < 0 || fee == null || fee < 0 || least == null || least < 1 || notice == null ||
        days == null || pct == null || pct < 0 || pct > 100) {
      return null;
    }
    final times = <(DateTime, DateTime)>[];
    for (final t in (j['taken_times'] is List ? j['taken_times'] as List : const [])) {
      if (t is! Map) continue;
      final s = _at(t['starts_at']), e = _at(t['ends_at']);
      if (s != null && e != null && e.isAfter(s)) times.add((s, e));
    }
    return Listing(id: id, kind: kind, title: title, area: area, maxGuests: guests, bedrooms: beds, priceMinor: price,
        feeMinor: fee, minUnits: least, noticeHours: notice, freeCancelDays: days, lateCancelPercent: pct,
        cancelTerms: _str(j['cancel_terms']) ?? '', description: j['description'] is String ? j['description'] as String : '',
        hostName: _str(j['host_name']), address: _str(j['address']), active: j['active'] != false,
        hiddenByDesk: j['hidden_by_desk'] == true, hiddenNote: _str(j['hidden_note']), missing: _strings(j['missing']),
        blocks: _list(j['blocks'], DayRange.fromJson), takenDays: _list(j['taken_days'], DayRange.fromJson),
        takenTimes: times, hostEmail: _str(j['host_email']), openBookings: _int(j['open_bookings']) ?? 0);
  }

  static List<Listing> listFrom(Object? rows) => _list(rows, fromJson);
}

/// The price and terms for chosen dates (`quote_stay`). Dropped if the lines do not add up.
class StayQuote {
  const StayQuote({required this.lines, required this.subtotal, required this.tax, required this.total,
      required this.units, required this.startsAt, required this.endsAt, required this.cancelTerms, this.checkIn,
      this.checkOut});
  final List<FareLine> lines;
  final Minor subtotal, tax, total;
  final int units;
  final DateTime startsAt, endsAt;
  final DateTime? checkIn, checkOut;
  final String cancelTerms;

  static StayQuote? fromJson(Object? j) {
    if (j is! Map) return null;
    final lines = _list(j['lines'], FareLine.fromJson);
    final sub = _int(j['subtotal_minor']), tax = _int(j['tax_minor']), total = _int(j['total_minor']);
    final units = _int(j['units']), s = _at(j['starts_at']), e = _at(j['ends_at']);
    if (lines.isEmpty || sub == null || tax == null || total == null || sub + tax != total || units == null ||
        units < 1 || s == null || e == null || !e.isAfter(s) ||
        lines.fold<int>(0, (a, l) => a + l.amountMinor) != total) {
      return null;
    }
    return StayQuote(lines: lines, subtotal: sub, tax: tax, total: total, units: units, startsAt: s, endsAt: e,
        cancelTerms: _str(j['cancel_terms']) ?? '', checkIn: _day(j['check_in']), checkOut: _day(j['check_out']));
  }
}

/// A stay or a charter, as the guest, the host or the desk sees it.
class StayBooking {
  const StayBooking({required this.id, required this.listingId, required this.kind, required this.title,
      required this.area, required this.startsAt, required this.endsAt, required this.units, required this.guests,
      required this.lines, required this.total, required this.status, required this.respondBy,
      this.cancelTerms = '', this.checkIn, this.checkOut, this.hostName, this.address, this.note, this.declineReason,
      this.cancelledBy, this.cancelReason, this.cancellationCharged, this.canCancel = false, this.cancelFee = 0,
      this.cancelMessage, this.guestFirstName, this.guestName, this.guestEmail, this.hostEmail});
  final String id, listingId, title, area, cancelTerms;
  final ListingKind kind;
  final DateTime startsAt, endsAt, respondBy;
  final DateTime? checkIn, checkOut;
  final int units, guests;
  final List<FareLine> lines;
  final Minor total;
  final Minor? cancellationCharged;
  final Minor cancelFee;
  final StayStatus status;
  final bool canCancel;
  final String? hostName, address, note, declineReason, cancelledBy, cancelReason, cancelMessage;
  final String? guestFirstName, guestName, guestEmail, hostEmail;

  /// "Fri, Dec 18 to Mon, Dec 21 · 3 nights" or "Sat, Dec 12 · 2:00 PM to 6:00 PM ET · 4 hours".
  String get when => checkIn != null && checkOut != null
      ? '${dayText(checkIn!)} to ${dayText(checkOut!)} · ${_plural(units, 'night')}'
      : '${windowText(startsAt, endsAt)} · ${_plural(units, 'hour')}';

  String get guestsText => _plural(guests, 'guest');

  /// What happened, for the guest.
  String get statusText => switch (status) {
        StayStatus.declined when declineReason != null => 'Declined: $declineReason',
        StayStatus.cancelled when cancelledBy == 'host' => 'Cancelled by the host: ${cancelReason ?? ''}',
        StayStatus.cancelled when cancelledBy == 'admin' => 'Cancelled by the desk: ${cancelReason ?? ''}',
        StayStatus.cancelled when (cancellationCharged ?? 0) > 0 =>
          'Cancelled · ${formatCad(cancellationCharged)} cancellation fee',
        _ => status.label,
      };

  /// What happened, for the host.
  String get hostStatusText => switch (status) {
        StayStatus.requested => 'New request · answer by ${TorontoTime.format(respondBy)}',
        StayStatus.cancelled when cancelledBy == 'customer' => 'Cancelled by the guest',
        StayStatus.cancelled when cancelReason != null => 'Cancelled: $cancelReason',
        _ => status.hostLabel,
      };

  static StayBooking? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), listing = _str(j['listing_id']), kind = ListingKind.fromDb(j['kind']);
    final title = _str(j['title']), area = _str(j['area']), status = StayStatus.fromDb(j['status']);
    final s = _at(j['starts_at']), e = _at(j['ends_at']), respond = _at(j['respond_by']);
    final units = _int(j['units']), guests = _int(j['guests']), total = _int(j['total_minor']);
    final lines = _list(j['lines'], FareLine.fromJson);
    if (id == null || listing == null || kind == null || title == null || area == null || status == null ||
        s == null || e == null || !e.isAfter(s) || respond == null || units == null || units < 1 || guests == null ||
        total == null || lines.isEmpty || lines.fold<int>(0, (a, l) => a + l.amountMinor) != total) {
      return null;
    }
    return StayBooking(id: id, listingId: listing, kind: kind, title: title, area: area, startsAt: s, endsAt: e,
        units: units, guests: guests, lines: lines, total: total, status: status, respondBy: respond,
        cancelTerms: _str(j['cancel_terms']) ?? '', checkIn: _day(j['check_in']), checkOut: _day(j['check_out']),
        hostName: _str(j['host_name']), address: _str(j['address']), note: _str(j['note']),
        declineReason: _str(j['decline_reason']), cancelledBy: _str(j['cancelled_by']),
        cancelReason: _str(j['cancel_reason']), cancellationCharged: _int(j['cancellation_charged_minor']),
        canCancel: j['can_cancel'] == true, cancelFee: _int(j['cancel_fee_minor']) ?? 0,
        cancelMessage: _str(j['cancel_message']), guestFirstName: _str(j['guest_first_name']),
        guestName: _str(j['guest_name']), guestEmail: _str(j['guest_email']), hostEmail: _str(j['host_email']));
  }

  static List<StayBooking> listFrom(Object? rows) => _list(rows, fromJson);
}

/// `my_host_desk`: the Partner app's Places and Stays.
class HostDesk {
  const HostDesk({required this.approved, this.missing = const [], this.listings = const [], this.bookings = const []});
  final bool approved;
  final List<String> missing;
  final List<Listing> listings;
  final List<StayBooking> bookings;

  List<StayBooking> get waiting => [for (final b in bookings) if (b.status == StayStatus.requested) b];
  List<StayBooking> get upcoming => [for (final b in bookings) if (b.status == StayStatus.accepted) b];
  List<StayBooking> get past => [for (final b in bookings) if (!b.status.isOpen) b];

  static HostDesk? fromJson(Object? j) {
    if (j is! Map || j['approved'] is! bool) return null;
    return HostDesk(approved: j['approved'] as bool, missing: _strings(j['missing']),
        listings: Listing.listFrom(j['listings']), bookings: StayBooking.listFrom(j['bookings']));
  }
}

// ---------------------------------------------------------------------------------------------------------------
// The host's listing form
// ---------------------------------------------------------------------------------------------------------------

/// What `save_listing` takes. Prices are typed in dollars.
class ListingDraft {
  ListingDraft({this.id, this.kind, this.title = '', this.description = '', this.area = '', this.address = '',
      this.maxGuests = 4, this.bedrooms = 2, this.price = '', this.fee = '0', this.minUnits = 1, this.noticeHours = 48,
      this.freeCancelDays = 14, this.lateCancelPercent = 50, this.active = true});
  factory ListingDraft.of(Listing l) => ListingDraft(id: l.id, kind: l.kind, title: l.title,
      description: l.description, area: l.area, address: l.address ?? '', maxGuests: l.maxGuests, bedrooms: l.bedrooms,
      price: (l.priceMinor / 100).toStringAsFixed(2), fee: (l.feeMinor / 100).toStringAsFixed(2), minUnits: l.minUnits,
      noticeHours: l.noticeHours, freeCancelDays: l.freeCancelDays, lateCancelPercent: l.lateCancelPercent,
      active: l.active);
  String? id;
  ListingKind? kind;
  String title, description, area, address, price, fee;
  int maxGuests, bedrooms, minUnits, noticeHours, freeCancelDays, lateCancelPercent;
  bool active;

  /// Exactly the fields `save_listing` accepts. Call only once [listingProblem] is null.
  Map<String, Object?> toJson() => {
        'id': ?id,
        'kind': kind!.db,
        'title': title.trim(),
        'description': description.trim(),
        'area': area.trim(),
        'address': address.trim(),
        'max_guests': maxGuests,
        'bedrooms': bedrooms,
        'price_minor': parseMinor(price),
        'fee_minor': parseMinor(fee),
        'min_units': minUnits,
        'notice_hours': noticeHours,
        'free_cancel_days': freeCancelDays,
        'late_cancel_percent': lateCancelPercent,
        'active': active,
      };
}

/// The notice offered in the form: 2 hours to 30 days.
const listingNotices = [2, 12, 24, 48, 72, 168, 336, 720];

/// Free cancellation offered in the form, in days before it starts.
const listingFreeCancelDays = [0, 1, 2, 3, 7, 14, 30, 60];

/// What is kept after that, in percent.
const listingLatePercents = [0, 25, 50, 75, 100];

/// What stops this listing from being saved, in the database's words (`save_listing`), or null.
String? listingProblem(ListingDraft d) {
  final k = d.kind;
  if (k == null) return 'Choose what kind of place this is.';
  final t = d.title.trim().length;
  if (t < 3 || t > 80) return 'Give the place a title (3 to 80 characters).';
  if (d.description.trim().length > 1000) return 'Keep the description to 1,000 characters.';
  final a = d.area.trim().length;
  if (a < 2 || a > 80) return 'Say where it is, as guests will see it (a town or a neighbourhood).';
  final ad = d.address.trim().length;
  if (ad < 5 || ad > 200) return 'Enter the address (or the marina and berth) guests are given once you accept.';
  if (d.maxGuests < 1 || d.maxGuests > 50) return 'Guests: 1 to 50.';
  if (d.bedrooms < 0 || d.bedrooms > 30) return 'Bedrooms (or cabins): 0 to 30.';
  final p = parseMinor(d.price);
  if (p == null || p < 5000 || p > 10000000) return 'Set a price per ${k.unit} between \$50 and \$100,000.';
  final f = parseMinor(d.fee);
  if (f == null || f > 1000000) return 'Set the ${k.feeLabel.toLowerCase()} fee between \$0 and \$10,000.';
  if (d.minUnits < 1 || d.minUnits > (k.isCharter ? 12 : 30)) {
    return k.isCharter ? 'The shortest charter: 1 to 12 hours.' : 'The shortest stay: 1 to 30 nights.';
  }
  if (d.noticeHours < 2 || d.noticeHours > 720) return 'Set the notice you need: 2 hours to 30 days.';
  if (d.freeCancelDays < 0 || d.freeCancelDays > 60) return 'Free cancellation: 0 to 60 days before it starts.';
  if (d.lateCancelPercent < 0 || d.lateCancelPercent > 100) return 'What is kept after that: 0 to 100 percent.';
  return null;
}

/// The terms in one sentence, as the database words them.
String cancelTermsText(int days, int percent) {
  if (percent == 0) return 'Free to cancel until it starts.';
  if (days == 0) return 'Free to cancel until it starts; $percent% of the total is kept after that.';
  return 'Free to cancel until ${_plural(days, 'day')} before it starts; after that $percent% of the total is kept.';
}

/// What a guest sends to `quote_stay` and `request_stay`: nights for a villa or residence, a start and hours for a
/// yacht. The note is left out when empty.
Map<String, Object?> stayChoiceJson(ListingKind kind, {DateTime? checkIn, DateTime? checkOut, DateTime? startsAt,
        int? hours, required int guests, String note = ''}) =>
    {
      if (!kind.isCharter) ...{'check_in': dayIso(checkIn!), 'check_out': dayIso(checkOut!)},
      if (kind.isCharter) ...{'starts_at': startsAt!.toUtc().toIso8601String(), 'hours': hours},
      'guests': guests,
      if (note.trim().isNotEmpty) 'note': note.trim(),
    };

/// The guest's note to the host.
String? stayNoteProblem(String note) => note.trim().length > 500 ? 'Keep the note to 500 characters.' : null;

// ---------------------------------------------------------------------------------------------------------------
// Hotels and flights through the desk
// ---------------------------------------------------------------------------------------------------------------

enum TravelKind {
  hotel('hotel', 'Hotel'),
  flight('flight', 'Flight');

  const TravelKind(this.db, this.label);
  final String db, label;
  static TravelKind? fromDb(Object? v) {
    for (final k in values) {
      if (k.db == v) return k;
    }
    return null;
  }
}

enum Cabin {
  economy('economy', 'Economy'),
  premiumEconomy('premium_economy', 'Premium economy'),
  business('business', 'Business'),
  first('first', 'First');

  const Cabin(this.db, this.label);
  final String db, label;
  static Cabin? fromDb(Object? v) {
    for (final c in values) {
      if (c.db == v) return c;
    }
    return null;
  }
}

enum TravelStatus {
  requested('requested', 'The desk is looking', 'New'),
  quoted('quoted', 'Options to choose from', 'Quoted'),
  accepted('accepted', 'Accepted: the desk is booking it', 'To book'),
  booked('booked', 'Booked', 'Booked'),
  cancelled('cancelled', 'Cancelled', 'Cancelled'),
  closed('closed', 'Not available', 'Closed');

  const TravelStatus(this.db, this.label, this.deskLabel);
  final String db, label, deskLabel;
  bool get isOpen => this == requested || this == quoted || this == accepted;
  static TravelStatus? fromDb(Object? v) {
    for (final s in values) {
      if (s.db == v) return s;
    }
    return null;
  }
}

class TravelLine {
  const TravelLine(this.label, this.amountMinor);
  final String label;
  final Minor amountMinor;
  static TravelLine? fromJson(Object? j) {
    if (j is! Map) return null;
    final l = _str(j['label']), a = _int(j['amount_minor']);
    return l == null || a == null || a < 0 ? null : TravelLine(l, a);
  }
}

/// An option the desk found with a supplier. The amounts are the supplier's, its taxes included.
class TravelQuote {
  const TravelQuote({required this.id, required this.supplier, required this.lines, required this.total,
      required this.terms, required this.validUntil, required this.status});
  final String id, supplier, terms;
  final List<TravelLine> lines;
  final Minor total;
  final DateTime validUntil;

  /// open, accepted, expired, withdrawn, superseded.
  final String status;

  bool get canAccept => status == 'open';

  static TravelQuote? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), sup = _str(j['supplier']), terms = _str(j['terms']), total = _int(j['total_minor']);
    final until = _at(j['valid_until']), status = _str(j['status']);
    final lines = _list(j['lines'], TravelLine.fromJson);
    if (id == null || sup == null || terms == null || total == null || until == null || status == null ||
        lines.isEmpty || lines.fold<int>(0, (a, l) => a + l.amountMinor) != total) {
      return null;
    }
    return TravelQuote(id: id, supplier: sup, lines: lines, total: total, terms: terms, validUntil: until,
        status: status);
  }
}

class TravelRequest {
  const TravelRequest({required this.id, required this.kind, required this.destination, required this.departOn,
      required this.travellers, required this.status, this.origin, this.returnOn, this.rooms, this.cabin,
      this.budget, this.notes = '', this.quotes = const [], this.bookingReference, this.closedNote, this.cancelledBy,
      this.cancelReason, this.customerName, this.customerEmail});
  final String id, destination, notes;
  final TravelKind kind;
  final DateTime departOn;
  final DateTime? returnOn;
  final int travellers;
  final int? rooms;
  final Cabin? cabin;
  final Minor? budget;
  final TravelStatus status;
  final List<TravelQuote> quotes;
  final String? origin, bookingReference, closedNote, cancelledBy, cancelReason, customerName, customerEmail;

  /// "Toronto Pearson to London Heathrow" or "Hotel in Paris".
  String get title => kind == TravelKind.flight ? '${origin ?? ''} to $destination' : 'Hotel in $destination';

  /// "Mon, Jan 4 to Fri, Jan 8 · 4 nights", "Mon, Jan 4 · one way".
  String get dates {
    final r = returnOn;
    if (kind == TravelKind.hotel && r != null) {
      return '${dayText(departOn)} to ${dayText(r)} · ${_plural(nightsBetween(departOn, r), 'night')}';
    }
    return r == null ? '${dayText(departOn)} · one way' : '${dayText(departOn)}, back ${dayText(r)}';
  }

  /// "2 travellers · Business" or "2 travellers · 1 room".
  String get party => '${_plural(travellers, 'traveller')} · '
      '${kind == TravelKind.flight ? cabin?.label ?? '' : _plural(rooms ?? 1, 'room')}';

  /// What happened, for the customer.
  String get statusText => switch (status) {
        TravelStatus.booked => 'Booked · reference ${bookingReference ?? ''}',
        TravelStatus.closed => 'Not available: ${closedNote ?? ''}',
        TravelStatus.cancelled when cancelledBy == 'admin' => 'Cancelled by the desk: ${cancelReason ?? ''}',
        _ => status.label,
      };

  TravelQuote? get accepted => quotes.where((q) => q.status == 'accepted').firstOrNull;

  /// The customer can cancel it themselves (nothing is booked with a supplier yet).
  bool get canCancel => status == TravelStatus.requested || status == TravelStatus.quoted;

  static TravelRequest? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), kind = TravelKind.fromDb(j['kind']), dest = _str(j['destination']);
    final depart = _day(j['depart_on']), trav = _int(j['travellers']), status = TravelStatus.fromDb(j['status']);
    if (id == null || kind == null || dest == null || depart == null || trav == null || trav < 1 || status == null) {
      return null;
    }
    return TravelRequest(id: id, kind: kind, destination: dest, departOn: depart, travellers: trav, status: status,
        origin: _str(j['origin']), returnOn: _day(j['return_on']), rooms: _int(j['rooms']),
        cabin: Cabin.fromDb(j['cabin']), budget: _int(j['budget_minor']),
        notes: j['notes'] is String ? j['notes'] as String : '', quotes: _list(j['quotes'], TravelQuote.fromJson),
        bookingReference: _str(j['booking_reference']), closedNote: _str(j['closed_note']),
        cancelledBy: _str(j['cancelled_by']), cancelReason: _str(j['cancel_reason']),
        customerName: _str(j['customer_name']), customerEmail: _str(j['customer_email']));
  }

  static List<TravelRequest> listFrom(Object? rows) => _list(rows, fromJson);
}

/// What `request_travel` takes. The budget is typed in dollars and optional.
class TravelDraft {
  TravelDraft({this.kind = TravelKind.flight, this.destination = '', this.origin = '', this.departOn, this.returnOn,
      this.travellers = 2, this.rooms = 1, this.cabin = Cabin.business, this.budget = '', this.notes = ''});
  TravelKind kind;
  String destination, origin, budget, notes;
  DateTime? departOn, returnOn;
  int travellers, rooms;
  Cabin cabin;

  /// Exactly the fields `request_travel` accepts for this kind. Call only once [travelProblem] is null.
  Map<String, Object?> toJson() => {
        'kind': kind.db,
        'destination': destination.trim(),
        if (kind == TravelKind.flight) 'origin': origin.trim(),
        'depart_on': dayIso(departOn!),
        if (returnOn != null) 'return_on': dayIso(returnOn!),
        'travellers': travellers,
        if (kind == TravelKind.hotel) 'rooms': rooms,
        if (kind == TravelKind.flight) 'cabin': cabin.db,
        if (budget.trim().isNotEmpty) 'budget_minor': parseMinor(budget),
        if (notes.trim().isNotEmpty) 'notes': notes.trim(),
      };
}

/// What stops this request from being sent, in the database's words (`request_travel`), or null. [today] is
/// Toronto's date.
String? travelProblem(TravelDraft d, {required DateTime today}) {
  final dest = d.destination.trim().length;
  if (dest < 2 || dest > 120) return 'Say where you are going (2 to 120 characters).';
  final o = d.origin.trim().length;
  if (d.kind == TravelKind.flight && (o < 2 || o > 120)) return 'Say where you fly from (2 to 120 characters).';
  final t = DateTime.utc(today.year, today.month, today.day);
  final dep = d.departOn == null ? null : DateTime.utc(d.departOn!.year, d.departOn!.month, d.departOn!.day);
  if (dep == null || !dep.isAfter(t) || dep.difference(t).inDays > 365) {
    return 'Choose a date from tomorrow, up to a year ahead.';
  }
  final ret = d.returnOn == null ? null : DateTime.utc(d.returnOn!.year, d.returnOn!.month, d.returnOn!.day);
  if (d.kind == TravelKind.hotel && (ret == null || !ret.isAfter(dep) || ret.difference(dep).inDays > 60)) {
    return 'Choose the day you leave: after the day you arrive, within 60 nights.';
  }
  if (d.kind == TravelKind.flight && ret != null && (ret.isBefore(dep) || ret.difference(dep).inDays > 365)) {
    return 'The return is on or after the day you leave, or leave it empty for one way.';
  }
  if (d.travellers < 1 || d.travellers > 20) return 'Travellers: 1 to 20.';
  if (d.kind == TravelKind.hotel && (d.rooms < 1 || d.rooms > 10)) return 'Rooms: 1 to 10.';
  if (d.budget.trim().isNotEmpty) {
    final b = parseMinor(d.budget);
    if (b == null || b > 100000000) return 'Set a budget up to \$1,000,000, or leave it empty.';
  }
  if (d.notes.trim().length > 1000) return 'Keep the notes to 1,000 characters.';
  return null;
}

/// The desk's quote form for a hotel or flight (`admin_quote_travel`), checked with the database's sentences.
String? travelQuoteProblem({required String supplier, required List<QuoteLineDraft> lines, required int? validDays,
    required String terms}) {
  final s = supplier.trim().length;
  if (s < 2 || s > 120) return 'Name the supplier (the hotel or the airline).';
  if (lines.isEmpty || lines.length > 12) return 'Add 1 to 12 lines.';
  for (final l in lines) {
    final a = l.amount;
    if (l.label.trim().isEmpty || l.label.trim().length > 120 || a == null || a < 0 || a > 100000000) {
      return 'Each line needs a description and an amount.';
    }
  }
  if (lines.fold<int>(0, (a, l) => a + l.amount!) <= 0) return 'The quote must be more than \$0.';
  if (validDays == null || validDays < 1 || validDays > 14) return 'A quote is valid for 1 to 14 days.';
  final t = terms.trim().length;
  if (t < 3 || t > 1000) return 'Write the supplier\'s terms: what can be changed or refunded.';
  return null;
}

Map<String, Object?> travelQuoteJson({required String supplier, required List<QuoteLineDraft> lines,
        required int validDays, required String terms}) =>
    {
      'supplier': supplier.trim(),
      'lines': [
        for (final l in lines) {'label': l.label.trim(), 'amount_minor': l.amount},
      ],
      'valid_days': validDays,
      'terms': terms.trim(),
    };
