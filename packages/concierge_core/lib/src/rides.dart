import 'booking_check.dart';
import 'category.dart';
import 'money.dart';
import 'quote.dart';
import 'ratings.dart';
import 'ride_status.dart';

/// Reading what the database sends. Every reader is tolerant: a row it cannot trust is dropped (returns `null`)
/// rather than shown wrong. An unknown status or car class is never guessed.

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _int(Object? v) => v is int ? v : (v is num && v == v.roundToDouble() ? v.toInt() : null);
double? _dbl(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;

/// A place as stored on a ride: {label, address, lat, lng}.
Place? placeFromJson(Object? j) {
  if (j is! Map) return null;
  final address = _str(j['address']), lat = _dbl(j['lat']), lng = _dbl(j['lng']);
  if (address == null || lat == null || lng == null) return null;
  return Place(_str(j['label']) ?? address, address, lat, lng);
}

/// What the app sends to `quote_ride` and `book_ride`.
Map<String, Object?> draftToJson(BookingDraft d) => {
      'category': d.category.db,
      'kind': d.kind.name,
      'mode': d.mode.name,
      if (d.pickup != null) 'pickup': d.pickup!.toJson(),
      if (d.kind == BookingKind.trip && d.dropoff != null) 'dropoff': d.dropoff!.toJson(),
      if (d.mode == BookingMode.reserve && d.pickupAt != null) 'pickup_at': d.pickupAt!.toUtc().toIso8601String(),
      if (d.kind == BookingKind.hourly && d.hours != null) 'hours': d.hours,
      'passengers': d.passengers,
      'bags': d.bags,
      if (d.businessAccountId != null) 'business_account': d.businessAccountId,
      if (d.businessAccountId == null && d.creditMinor > 0) 'credit_minor': d.creditMinor,
      if (d.note.trim().isNotEmpty) 'note': d.note.trim(),
    };

/// Whether the customer may still change the note: until the ride starts.
bool noteChangeable(RideStatus s) =>
    !{RideStatus.inProgress, RideStatus.completed, RideStatus.cancelled, RideStatus.noDriver}.contains(s);

/// One row of the `rides` table, for lists.
class RideSummary {
  const RideSummary({required this.id, required this.status, required this.category, required this.hourly,
      required this.pickup, required this.dropoff, required this.pickupAt, required this.total, this.finalTotal,
      this.cancellationCharged, this.hours, this.note});
  final String id;

  /// The customer's note for the chauffeur (a flight number, the name for the sign, a child seat).
  final String? note;
  final RideStatus status;
  final Category category;
  final bool hourly;
  final Place pickup;
  final Place? dropoff;
  final DateTime pickupAt;
  final Minor total;
  final Minor? finalTotal, cancellationCharged;
  final int? hours;

  /// What the customer pays or paid: the cancellation fee for a cancelled ride, the final total once completed,
  /// otherwise the quoted total.
  Minor get amountDue => switch (status) {
        RideStatus.cancelled || RideStatus.noDriver => cancellationCharged ?? 0,
        RideStatus.completed => finalTotal ?? total,
        _ => total,
      };

  /// The same ride with another note (as the database answers after `set_ride_note`).
  RideSummary withNote(String? n) => RideSummary(id: id, status: status, category: category, hourly: hourly,
      pickup: pickup, dropoff: dropoff, pickupAt: pickupAt, total: total, finalTotal: finalTotal,
      cancellationCharged: cancellationCharged, hours: hours, note: n);

  String get title => hourly ? '${category.label} · ${hours ?? '?'} h from ${pickup.label}' : '${pickup.label} → ${dropoff?.label ?? ''}';

  static RideSummary? fromRow(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), status = RideStatus.fromDb(j['status'] as String?);
    final category = Category.fromDb(j['category'] as String?), pickup = placeFromJson(j['pickup']);
    final at = _time(j['pickup_at']), total = _int(j['total_minor']);
    final hourly = j['kind'] == 'hourly';
    if (id == null || status == null || category == null || pickup == null || at == null || total == null) return null;
    final dropoff = placeFromJson(j['dropoff']);
    if (!hourly && dropoff == null) return null;
    return RideSummary(id: id, status: status, category: category, hourly: hourly, pickup: pickup, dropoff: dropoff,
        pickupAt: at, total: total, finalTotal: _int(j['final_total_minor']),
        cancellationCharged: _int(j['cancellation_charged_minor']), hours: _int(j['hours']),
        note: _str(j['chauffeur_note']));
  }

  static List<RideSummary> listFrom(Object? rows) =>
      [for (final r in (rows is List ? rows : const [])) ?RideSummary.fromRow(r)];
}

class RideEvent {
  const RideEvent(this.at, this.status, this.note);
  final DateTime at;
  final RideStatus? status;
  final String note;
}

class VehicleView {
  const VehicleView(this.make, this.model, this.colour, this.plate);
  final String make, model, colour, plate;
  String get line => '$colour $make $model · $plate';
}

/// `ride_detail`: what this person may see of one ride.
class RideDetail {
  const RideDetail({required this.summary, required this.side, required this.lines, required this.cancelFee,
      required this.freeCancelMinutes, required this.events, this.chauffeurName, this.chauffeurLat, this.chauffeurLng,
      this.vehicle, this.customerFirstName, this.passengers = 1, this.bags = 0, this.km, this.minutes,
      this.creditUsed = 0, this.rating, this.rateUntil, this.lostUntil});
  final RideSummary summary;

  /// The customer's rating of this finished ride (the customer and the desk only), and until when they may still
  /// rate it (null once rated, too late, or not finished).
  final RideRating? rating;
  final DateTime? rateUntil;

  /// Until when the customer may report something left in the car (null when not finished or too late).
  final DateTime? lostUntil;

  /// customer, chauffeur, offered (a chauffeur looking at an offer) or admin.
  final String side;
  final List<FareLine> lines;
  final Minor cancelFee;
  final int freeCancelMinutes;
  final List<RideEvent> events;
  final String? chauffeurName;
  final double? chauffeurLat, chauffeurLng;
  final VehicleView? vehicle;
  final String? customerFirstName;
  final int passengers, bags;
  final double? km;
  final int? minutes;

  /// Wallet credit that paid part of this ride (the customer and the desk only). Given back if it is cancelled,
  /// less any cancellation fee.
  final Minor creditUsed;

  /// The same ride with another note for the chauffeur.
  RideDetail withNote(String? n) => RideDetail(summary: summary.withNote(n), side: side, lines: lines,
      cancelFee: cancelFee, freeCancelMinutes: freeCancelMinutes, events: events, chauffeurName: chauffeurName,
      chauffeurLat: chauffeurLat, chauffeurLng: chauffeurLng, vehicle: vehicle, customerFirstName: customerFirstName,
      passengers: passengers, bags: bags, km: km, minutes: minutes, creditUsed: creditUsed, rating: rating,
      rateUntil: rateUntil, lostUntil: lostUntil);

  /// The same ride once rated (as the database answers after `rate_ride`).
  RideDetail rated(RideRating r) => RideDetail(summary: summary, side: side, lines: lines, cancelFee: cancelFee,
      freeCancelMinutes: freeCancelMinutes, events: events, chauffeurName: chauffeurName, chauffeurLat: chauffeurLat,
      chauffeurLng: chauffeurLng, vehicle: vehicle, customerFirstName: customerFirstName, passengers: passengers,
      bags: bags, km: km, minutes: minutes, creditUsed: creditUsed, rating: r, lostUntil: lostUntil);

  static RideDetail? fromJson(Object? j) {
    if (j is! Map) return null;
    final summary = RideSummary.fromRow(j);
    final side = _str(j['side']);
    if (summary == null || side == null) return null;
    final lines = <FareLine>[];
    for (final l in (j['lines'] is List ? j['lines'] as List : const [])) {
      final f = FareLine.fromJson(l);
      if (f == null) return null;
      lines.add(f);
    }
    final c = j['chauffeur'], v = j['vehicle'];
    VehicleView? vehicle;
    if (v is Map) {
      final make = _str(v['make']), model = _str(v['model']), colour = _str(v['colour']), plate = _str(v['plate']);
      if (make != null && model != null && colour != null && plate != null) vehicle = VehicleView(make, model, colour, plate);
    }
    return RideDetail(
      summary: summary,
      side: side,
      lines: lines,
      cancelFee: _int(j['cancel_fee_minor']) ?? 0,
      freeCancelMinutes: _int(j['free_cancel_minutes']) ?? 0,
      events: [
        for (final e in (j['events'] is List ? j['events'] as List : const []))
          if (e is Map && _time(e['at']) != null && _str(e['note']) != null)
            RideEvent(_time(e['at'])!, RideStatus.fromDb(e['status'] as String?), e['note'] as String),
      ],
      chauffeurName: c is Map ? _str(c['name']) : null,
      chauffeurLat: c is Map ? _dbl(c['lat']) : null,
      chauffeurLng: c is Map ? _dbl(c['lng']) : null,
      vehicle: vehicle,
      customerFirstName: _str(j['customer_first_name']),
      passengers: _int(j['passengers']) ?? 1,
      bags: _int(j['bags']) ?? 0,
      km: _dbl(j['km']),
      minutes: _int(j['minutes']),
      creditUsed: _int(j['credit_used_minor']) ?? 0,
      rating: RideRating.fromJson(j['rating']),
      rateUntil: _time(j['rate_until']),
      lostUntil: _time(j['lost_until']),
    );
  }
}

/// `cancel_terms`: whether the customer may cancel now, and what it costs.
class CancelTerms {
  const CancelTerms(this.canCancel, this.fee, this.message);
  final bool canCancel;
  final Minor fee;
  final String message;
  static CancelTerms? fromJson(Object? j) {
    if (j is! Map || j['can_cancel'] is! bool || _int(j['fee_minor']) == null || _str(j['message']) == null) return null;
    return CancelTerms(j['can_cancel'] as bool, _int(j['fee_minor'])!, j['message'] as String);
  }
}

/// A pending offer to this chauffeur (`offers` row).
class Offer {
  const Offer(this.id, this.rideId, this.expiresAt);
  final String id, rideId;
  final DateTime expiresAt;
  static Offer? fromRow(Object? j) {
    if (j is! Map || j['status'] != 'pending') return null;
    final id = _str(j['id']), ride = _str(j['ride_id']), at = _time(j['expires_at']);
    if (id == null || ride == null || at == null) return null;
    return Offer(id, ride, at);
  }
}

/// The signed-in chauffeur (`chauffeurs` row).
class ChauffeurMe {
  const ChauffeurMe(this.id, this.displayName, this.approved, this.online);
  final String id, displayName;
  final bool approved, online;
  static ChauffeurMe? fromRow(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), name = _str(j['display_name']);
    if (id == null || name == null || j['approved'] is! bool || j['online'] is! bool) return null;
    return ChauffeurMe(id, name, j['approved'] as bool, j['online'] as bool);
  }
}

/// A rate (`rates` row), for the admin. Every money field is cents.
class Rate {
  const Rate(this.category, this.fields, this.active);
  final Category category;

  /// The editable whole-number fields, by column name.
  final Map<String, int> fields;
  final bool active;

  static const editable = [
    'base_minor', 'per_km_minor', 'per_min_minor', 'min_fare_minor', 'hourly_minor', 'min_hours',
    'cancel_fee_minor', 'free_cancel_minutes', 'included_km_per_hour', 'free_wait_minutes', 'wait_per_min_minor',
    'extra_stop_minor', 'over_km_minor', 'seats', 'bags',
  ];
  static bool isMoney(String field) => field.endsWith('_minor');
  static const labels = {
    'base_minor': 'Base fare', 'per_km_minor': 'Per km', 'per_min_minor': 'Per minute', 'min_fare_minor': 'Minimum fare',
    'hourly_minor': 'Per hour', 'min_hours': 'Minimum hours', 'cancel_fee_minor': 'Late cancellation fee',
    'free_cancel_minutes': 'Free cancellation until (minutes before)', 'included_km_per_hour': 'Km included per hour',
    'free_wait_minutes': 'Free waiting (minutes)', 'wait_per_min_minor': 'Waiting per minute',
    'extra_stop_minor': 'Extra stop', 'over_km_minor': 'Per km over the allowance', 'seats': 'Seats', 'bags': 'Bags',
  };

  static Rate? fromRow(Object? j) {
    if (j is! Map) return null;
    final c = Category.fromDb(j['category'] as String?);
    if (c == null || j['active'] is! bool) return null;
    final f = <String, int>{};
    for (final k in editable) {
      final v = _int(j[k]);
      if (v == null) return null;
      f[k] = v;
    }
    return Rate(c, f, j['active'] as bool);
  }
}

/// A chauffeur the desk may offer a ride to (the database's `admin_ride_candidates`), nearest first.
class RideCandidate {
  const RideCandidate({required this.chauffeurId, required this.name, required this.online, required this.available,
      required this.km, required this.car, required this.pending, required this.declined});
  final String chauffeurId, name;
  final bool online;

  /// Said they work at the time of a reservation.
  final bool available;

  /// Distance to the pickup; null when the chauffeur's position is not known.
  final double? km;

  /// "Black GMC Yukon · ABCD123".
  final String car;

  /// The offer is with them now; they declined it earlier.
  final bool pending, declined;

  /// What the desk reads under the name.
  String get facts => [
        online ? 'Online' : 'Offline',
        if (available) 'works then',
        km == null ? 'position not known' : '${km!.toStringAsFixed(1)} km away',
        if (pending) 'has the offer now',
        if (declined) 'declined earlier',
      ].join(' · ');

  static RideCandidate? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['chauffeur_id']), name = _str(j['display_name']), v = j['vehicle'];
    if (id == null || name == null || v is! Map) return null;
    final km = j['km'];
    if (km != null && km is! num) return null;
    final car = [
      [_str(v['colour']), _str(v['make']), _str(v['model'])].whereType<String>().join(' '),
      ?_str(v['plate']),
    ].where((x) => x.isNotEmpty).join(' · ');
    return RideCandidate(chauffeurId: id, name: name, online: j['online'] == true, available: j['available'] == true,
        km: (km as num?)?.toDouble(), car: car, pending: j['pending'] == true, declined: j['declined'] == true);
  }

  static List<RideCandidate> listFrom(Object? rows) =>
      [for (final x in (rows is List ? rows : const [])) ?fromJson(x)];
}
