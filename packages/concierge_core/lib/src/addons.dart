import 'money.dart';
import 'toronto_time.dart';

/// Add-ons: services booked with a ride (photo and video, makeup and hair, spa and massage, fitness, a private chef,
/// a butler). Read from `addons_for_ride`, `my_service_desk` and the desk's functions; tolerant like the other
/// readers (a row that cannot be trusted is dropped). The database decides prices, times and who may do what.

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _int(Object? v) => v is int ? v : (v is num && v == v.roundToDouble() ? v.toInt() : null);
DateTime? _at(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;
List<String> _strings(Object? v) => [for (final x in (v is List ? v : const [])) if (x is String && x.isNotEmpty) x];

enum ServiceCategory {
  photoVideo('photo_video', 'Photo and video'),
  beauty('beauty', 'Makeup and hair'),
  wellness('wellness', 'Spa and massage'),
  fitness('fitness', 'Fitness'),
  chef('chef', 'Private chef'),
  butler('butler', 'Butler');

  const ServiceCategory(this.db, this.label);
  final String db, label;
  static ServiceCategory? fromDb(Object? v) {
    for (final c in values) {
      if (c.db == v) return c;
    }
    return null;
  }
}

enum AddonPlace {
  pickup('pickup', 'At the pickup', 'Done at the pickup address, finishing as the chauffeur arrives.'),
  dropoff('dropoff', 'At the drop-off', 'Starts at the drop-off address when the ride arrives.');

  const AddonPlace(this.db, this.label, this.line);
  final String db, label, line;
  static AddonPlace? fromDb(Object? v) {
    for (final p in values) {
      if (p.db == v) return p;
    }
    return null;
  }
}

enum AddonStatus {
  requested('requested', 'Waiting for the partner', 'New request'),
  accepted('accepted', 'Confirmed', 'Accepted'),
  declined('declined', 'Declined', 'Declined'),
  cancelled('cancelled', 'Cancelled', 'Cancelled'),
  expired('expired', 'No answer in time', 'Expired'),
  completed('completed', 'Done', 'Done');

  const AddonStatus(this.db, this.label, this.partnerLabel);
  final String db, label, partnerLabel;
  bool get isOpen => this == requested || this == accepted;
  static AddonStatus? fromDb(Object? v) {
    for (final s in values) {
      if (s.db == v) return s;
    }
    return null;
  }
}

/// "45 min", "1 h", "1 h 30 min".
String durationText(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h $m min';
}

/// "12 hours' notice", "1 day's notice", "2 days' notice".
String noticeText(int hours) {
  if (hours % 24 == 0) {
    final d = hours ~/ 24;
    return d == 1 ? '1 day\'s notice' : '$d days\' notice';
  }
  return '$hours hours\' notice';
}

/// "Sat, Dec 5 · 7:00 PM to 8:30 PM ET" (the end's date only when it is another day).
String windowText(DateTime start, DateTime end) {
  final s = TorontoTime.format(start), e = TorontoTime.format(end);
  final sDay = s.split(' · ').first, eDay = e.split(' · ').first;
  final sClock = s.split(' · ').last.replaceAll(' ET', '');
  return sDay == eDay ? '$sDay · $sClock to ${e.split(' · ').last}' : '$sDay · $sClock to $e';
}

/// A partner's offer, as the partner (with what it still needs and the desk's note) or the desk sees it.
class ServiceOffer {
  const ServiceOffer({required this.id, required this.category, required this.title, required this.priceMinor,
      required this.durationMinutes, required this.minNoticeHours, required this.place, this.description = '',
      this.active = true, this.hiddenByDesk = false, this.hiddenNote, this.missing = const [], this.providerName,
      this.providerEmail, this.openRequests = 0});
  final String id, title, description;
  final ServiceCategory category;
  final Minor priceMinor;
  final int durationMinutes, minNoticeHours, openRequests;
  final AddonPlace place;
  final bool active, hiddenByDesk;
  final String? hiddenNote, providerName, providerEmail;

  /// The documents still needed before customers see it.
  final List<String> missing;

  /// Seen by customers now: switched on, not hidden by the desk, nothing missing.
  bool get live => active && !hiddenByDesk && missing.isEmpty;

  /// "CA$300.00 + tax · 1 h · At the drop-off · 24 hours' notice"
  String get summary => '${formatCad(priceMinor)} + tax · ${durationText(durationMinutes)} · ${place.label} · '
      '${noticeText(minNoticeHours)}';

  /// Where it stands for the partner, in a sentence.
  String get standing {
    if (hiddenByDesk) return 'Hidden by the desk: ${hiddenNote ?? ''}';
    if (!active) return 'Switched off: customers do not see it.';
    if (missing.isNotEmpty) return 'Not shown yet: ${missing.join(', ')} needed.';
    return 'Shown to customers.';
  }

  static ServiceOffer? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), c = ServiceCategory.fromDb(j['category']), title = _str(j['title']);
    final price = _int(j['price_minor']), dur = _int(j['duration_minutes']), notice = _int(j['min_notice_hours']);
    final place = AddonPlace.fromDb(j['place']);
    if (id == null || c == null || title == null || price == null || price < 0 || dur == null || dur <= 0 ||
        notice == null || place == null) {
      return null;
    }
    return ServiceOffer(id: id, category: c, title: title, priceMinor: price, durationMinutes: dur,
        minNoticeHours: notice, place: place, description: j['description'] is String ? j['description'] as String : '',
        active: j['active'] != false, hiddenByDesk: j['hidden_by_desk'] == true, hiddenNote: _str(j['hidden_note']),
        missing: _strings(j['missing']), providerName: _str(j['provider_name']),
        providerEmail: _str(j['provider_email']), openRequests: _int(j['open_requests']) ?? 0);
  }
}

/// An offer this ride can take: when it would happen and what it costs with tax.
class AddonOption {
  const AddonOption({required this.id, required this.category, required this.title, required this.providerName,
      required this.place, required this.startsAt, required this.endsAt, required this.priceMinor,
      required this.taxMinor, required this.totalMinor, required this.durationMinutes, this.description = ''});
  final String id, title, providerName, description;
  final ServiceCategory category;
  final AddonPlace place;
  final DateTime startsAt, endsAt;
  final Minor priceMinor, taxMinor, totalMinor;
  final int durationMinutes;

  String get priceText => '${formatCad(totalMinor)} (${formatCad(priceMinor)} + ${formatCad(taxMinor)} tax)';

  static AddonOption? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), c = ServiceCategory.fromDb(j['category']), title = _str(j['title']);
    final who = _str(j['provider_name']), place = AddonPlace.fromDb(j['place']);
    final start = _at(j['starts_at']), end = _at(j['ends_at']);
    final price = _int(j['price_minor']), tax = _int(j['tax_minor']), total = _int(j['total_minor']);
    final dur = _int(j['duration_minutes']);
    if (id == null || c == null || title == null || who == null || place == null || start == null || end == null ||
        !end.isAfter(start) || price == null || tax == null || total == null || price < 0 || tax < 0 ||
        price + tax != total || dur == null) {
      return null;
    }
    return AddonOption(id: id, category: c, title: title, providerName: who, place: place, startsAt: start,
        endsAt: end, priceMinor: price, taxMinor: tax, totalMinor: total, durationMinutes: dur,
        description: j['description'] is String ? j['description'] as String : '');
  }
}

/// An add-on asked for on a ride, as the customer, the partner or the desk sees it.
class RideAddon {
  const RideAddon({required this.id, required this.rideId, required this.category, required this.title,
      required this.place, required this.placeLabel, required this.startsAt, required this.endsAt,
      required this.priceMinor, required this.taxMinor, required this.totalMinor, required this.status,
      required this.respondBy, this.providerName, this.address, this.note, this.declineReason, this.cancelledBy,
      this.cancelReason, this.canCancel = false, this.cancelMessage, this.customerFirstName, this.rideStatus,
      this.canComplete = false, this.customerName, this.customerEmail, this.providerEmail});
  final String id, rideId, title, placeLabel;
  final ServiceCategory category;
  final AddonPlace place;
  final DateTime startsAt, endsAt, respondBy;
  final Minor priceMinor, taxMinor, totalMinor;
  final AddonStatus status;
  final String? providerName, address, note, declineReason, cancelledBy, cancelReason, cancelMessage;
  final bool canCancel, canComplete;
  final String? customerFirstName, rideStatus, customerName, customerEmail, providerEmail;

  String get when => windowText(startsAt, endsAt);
  String get where => address == null ? placeLabel : '$placeLabel · $address';

  /// What happened, for the customer: the status, and why when it did not go ahead.
  String get statusText => switch (status) {
        AddonStatus.declined when declineReason != null => 'Declined: $declineReason',
        AddonStatus.cancelled when cancelReason != null =>
          cancelledBy == 'provider' ? 'Cancelled by the partner: $cancelReason' : 'Cancelled: $cancelReason',
        _ => status.label,
      };

  /// What happened, for the partner.
  String get partnerStatusText => switch (status) {
        AddonStatus.requested => 'New request · answer by ${TorontoTime.format(respondBy)}',
        AddonStatus.cancelled when cancelledBy == 'customer' => 'Cancelled by the customer',
        AddonStatus.cancelled when cancelReason != null => 'Cancelled: $cancelReason',
        _ => status.partnerLabel,
      };

  static RideAddon? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), ride = _str(j['ride_id']), c = ServiceCategory.fromDb(j['category']);
    final title = _str(j['title']), place = AddonPlace.fromDb(j['place']), status = AddonStatus.fromDb(j['status']);
    final start = _at(j['starts_at']), end = _at(j['ends_at']), respond = _at(j['respond_by']);
    final price = _int(j['price_minor']), tax = _int(j['tax_minor']), total = _int(j['total_minor']);
    if (id == null || ride == null || c == null || title == null || place == null || status == null ||
        start == null || end == null || !end.isAfter(start) || respond == null || price == null || tax == null ||
        total == null || price < 0 || tax < 0 || price + tax != total) {
      return null;
    }
    final addr = j['address'];
    String? label, line;
    if (addr is Map) {
      label = _str(addr['label']);
      line = _str(addr['address']);
    }
    return RideAddon(id: id, rideId: ride, category: c, title: title, place: place,
        placeLabel: label ?? place.label, address: line, startsAt: start, endsAt: end, priceMinor: price,
        taxMinor: tax, totalMinor: total, status: status, respondBy: respond, providerName: _str(j['provider_name']),
        note: _str(j['note']), declineReason: _str(j['decline_reason']), cancelledBy: _str(j['cancelled_by']),
        cancelReason: _str(j['cancel_reason']), canCancel: j['can_cancel'] == true,
        cancelMessage: _str(j['cancel_message']), customerFirstName: _str(j['customer_first_name']),
        rideStatus: _str(j['ride_status']), canComplete: j['can_complete'] == true,
        customerName: _str(j['customer_name']), customerEmail: _str(j['customer_email']),
        providerEmail: _str(j['provider_email']));
  }
}

/// `addons_for_ride`: what can be added to a ride, and what it has.
class RideAddons {
  const RideAddons({required this.canAdd, this.options = const [], this.addons = const []});
  final bool canAdd;
  final List<AddonOption> options;
  final List<RideAddon> addons;

  static RideAddons? fromJson(Object? j) {
    if (j is! Map || j['can_add'] is! bool) return null;
    return RideAddons(
      canAdd: j['can_add'] as bool,
      options: [for (final o in (j['offers'] is List ? j['offers'] as List : const [])) ?AddonOption.fromJson(o)],
      addons: [for (final a in (j['addons'] is List ? j['addons'] as List : const [])) ?RideAddon.fromJson(a)],
    );
  }
}

/// `my_service_desk`: the Partner app's Offers and Requests.
class ServiceDesk {
  const ServiceDesk({required this.approved, this.missing = const [], this.offers = const [], this.requests = const []});
  final bool approved;
  final List<String> missing;
  final List<ServiceOffer> offers;
  final List<RideAddon> requests;

  List<RideAddon> get waiting => [for (final r in requests) if (r.status == AddonStatus.requested) r];
  List<RideAddon> get booked => [for (final r in requests) if (r.status == AddonStatus.accepted) r];
  List<RideAddon> get past => [for (final r in requests) if (!r.status.isOpen) r];

  static ServiceDesk? fromJson(Object? j) {
    if (j is! Map || j['approved'] is! bool) return null;
    return ServiceDesk(
      approved: j['approved'] as bool,
      missing: _strings(j['missing']),
      offers: [for (final o in (j['offers'] is List ? j['offers'] as List : const [])) ?ServiceOffer.fromJson(o)],
      requests: [for (final r in (j['requests'] is List ? j['requests'] as List : const [])) ?RideAddon.fromJson(r)],
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------
// The partner's offer form
// ---------------------------------------------------------------------------------------------------------------

/// What `save_offer` takes. The price is typed in dollars.
class OfferDraft {
  OfferDraft({this.id, this.category, this.title = '', this.description = '', this.price = '',
      this.durationMinutes = 60, this.minNoticeHours = 24, this.place, this.active = true});
  factory OfferDraft.of(ServiceOffer o) => OfferDraft(id: o.id, category: o.category, title: o.title,
      description: o.description, price: (o.priceMinor / 100).toStringAsFixed(2), durationMinutes: o.durationMinutes,
      minNoticeHours: o.minNoticeHours, place: o.place, active: o.active);
  String? id;
  ServiceCategory? category;
  String title, description, price;
  int durationMinutes, minNoticeHours;
  AddonPlace? place;
  bool active;

  /// Exactly the fields `save_offer` accepts. Call only once [offerProblem] is null.
  Map<String, Object?> toJson() => {
        'id': ?id,
        'category': category!.db,
        'title': title.trim(),
        'description': description.trim(),
        'price_minor': parseMinor(price),
        'duration_minutes': durationMinutes,
        'min_notice_hours': minNoticeHours,
        'place': place!.db,
        'active': active,
      };
}

/// The durations offered in the form: 15 minutes to 12 hours, in steps of 15.
const offerDurations = [15, 30, 45, 60, 90, 120, 180, 240, 300, 360, 480, 600, 720];

/// The notice offered in the form: 2 hours to 7 days.
const offerNotices = [2, 4, 12, 24, 48, 72, 168];

/// What stops this offer from being saved, in the database's words (`save_offer`), or null.
String? offerProblem(OfferDraft d) {
  if (d.category == null) return 'Choose what kind of service this is.';
  final t = d.title.trim().length;
  if (t < 3 || t > 80) return 'Give the offer a title (3 to 80 characters).';
  if (d.description.trim().length > 500) return 'Keep the description to 500 characters.';
  final p = parseMinor(d.price);
  if (p == null || p < 1000 || p > 1000000) return 'Set a price between \$10 and \$10,000.';
  if (d.durationMinutes < 15 || d.durationMinutes > 720 || d.durationMinutes % 15 != 0) {
    return 'Set how long it takes: 15 minutes to 12 hours, in steps of 15 minutes.';
  }
  if (d.minNoticeHours < 2 || d.minNoticeHours > 168) return 'Set the notice you need: 2 hours to 7 days.';
  if (d.place == null) return 'Choose where it happens: at the pickup or at the drop-off.';
  return null;
}

/// The customer's note to the partner (`request_addon`).
String? addonNoteProblem(String note) => note.trim().length > 300 ? 'Keep the note to 300 characters.' : null;
