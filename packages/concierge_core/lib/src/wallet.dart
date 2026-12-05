import 'booking_check.dart';
import 'category.dart';
import 'money.dart';
import 'partners.dart';
import 'ride_status.dart';
import 'rides.dart';

/// The wallet: points, credit, monthly plans and weekly schedules, read from the database's answers
/// (`my_wallet`, `my_schedules`, the desk's `admin_*`). Tolerant like the other readers: a row that cannot be
/// trusted is dropped, never shown wrong. The database decides every amount; these classes only describe it.

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _int(Object? v) => v is int ? v : (v is num && v == v.roundToDouble() ? v.toInt() : null);
bool? _bool(Object? v) => v is bool ? v : null;
DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;
DateTime? _date(Object? v) {
  if (v is! String) return null;
  final d = DateTime.tryParse(v);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

List<T> _list<T>(Object? v, T? Function(Object?) read) => [for (final x in (v is List ? v : const [])) ?read(x)];

/// "12,500"
String groupDigits(int n) =>
    '${n < 0 ? '-' : ''}${n.abs().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}';

/// "1 point", "1,200 points"
String formatPoints(int n) => '${groupDigits(n)} ${n.abs() == 1 ? 'point' : 'points'}';

/// One lot of credit: from a plan month, from points, or from the desk. Spent earliest-expiring first.
class CreditLot {
  const CreditLot({
    required this.id,
    required this.source,
    required this.amount,
    required this.remaining,
    required this.createdAt,
    this.expiresAt,
    this.note,
  });
  final String id;

  /// plan, points or desk.
  final String source;
  final Minor amount, remaining;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final String? note;

  String get label => switch (source) {
    'plan' => 'Plan credit',
    'points' => 'From points',
    _ => note ?? 'From the CONCIERGE desk',
  };

  static CreditLot? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), source = _str(j['source']), amount = _int(j['amount_minor']);
    final remaining = _int(j['remaining_minor']), created = _time(j['created_at']);
    if (id == null || amount == null || remaining == null || created == null) return null;
    if (!const ['plan', 'points', 'desk'].contains(source)) return null;
    if (remaining < 0 || remaining > amount) return null;
    final expires = j['expires_at'];
    if (expires != null && _time(expires) == null) return null;
    return CreditLot(
      id: id,
      source: source!,
      amount: amount,
      remaining: remaining,
      createdAt: created,
      expiresAt: _time(expires),
      note: _str(j['note']),
    );
  }
}

/// A line of the wallet's history: points earned or spent, credit added, spent on a ride, or given back.
class WalletActivity {
  const WalletActivity(this.at, this.isPoints, this.amount, this.label);
  final DateTime at;

  /// Points (a count) or credit (cents).
  final bool isPoints;
  final int amount;
  final String label;

  /// "+120 points", "-CA$40.00"
  String get amountText {
    final sign = amount > 0 ? '+' : (amount < 0 ? '-' : '');
    return isPoints ? '$sign${formatPoints(amount.abs())}' : '$sign${formatCad(amount.abs())}';
  }

  static WalletActivity? fromJson(Object? j) {
    if (j is! Map) return null;
    final at = _time(j['at']), kind = _str(j['kind']), amount = _int(j['amount']), label = _str(j['label']);
    if (at == null || amount == null || label == null || (kind != 'points' && kind != 'credit')) return null;
    return WalletActivity(at, kind == 'points', amount, label);
  }
}

/// A monthly plan as offered: the price (plus tax) buys a month's credit, and points earn faster while it is paid.
class PlanOffer {
  const PlanOffer({
    required this.id,
    required this.name,
    required this.description,
    required this.price,
    required this.tax,
    required this.total,
    required this.credit,
    required this.creditValidDays,
    required this.pointsMultiplier,
    required this.active,
    this.subscribers,
  });
  final String id, name, description;
  final Minor price, tax, total, credit;
  final int creditValidDays, pointsMultiplier;
  final bool active;

  /// The desk only: people on this plan now.
  final int? subscribers;

  /// "CA$600.00 of rides each month, for 60 days · 2x points"
  String get summary => [
    '${formatCad(credit)} of rides each month, usable for $creditValidDays days',
    if (pointsMultiplier > 1) '${pointsMultiplier}x points',
  ].join(' · ');

  /// "CA$565.00 a month (CA$500.00 + tax)"
  String get priceText => '${formatCad(total)} a month (${formatCad(price)} + tax)';

  static PlanOffer? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), name = _str(j['name']);
    final price = _int(j['price_minor']), tax = _int(j['tax_minor']), total = _int(j['total_minor']);
    final credit = _int(j['credit_minor']), days = _int(j['credit_valid_days']), mult = _int(j['points_multiplier']);
    final active = _bool(j['active']);
    if (id == null || name == null || price == null || tax == null || total == null || credit == null) return null;
    if (days == null || mult == null || active == null || price + tax != total) return null;
    return PlanOffer(
      id: id,
      name: name,
      description: j['description'] is String ? j['description'] as String : '',
      price: price,
      tax: tax,
      total: total,
      credit: credit,
      creditValidDays: days,
      pointsMultiplier: mult,
      active: active,
      subscribers: _int(j['subscribers']),
    );
  }

  static List<PlanOffer> listFrom(Object? v) => _list(v, fromJson);
}

enum PeriodStatus {
  due('due', 'Waiting for payment'),
  paid('paid', 'Paid'),
  voided('void', 'Void');

  const PeriodStatus(this.db, this.label);
  final String db, label;
  static PeriodStatus? fromDb(Object? v) {
    for (final s in values) {
      if (s.db == v) return s;
    }
    return null;
  }
}

/// One month of a plan. Its price, tax and credit were copied in when it began, so a later change to the plan never
/// changes it. The desk also reads who it is for.
class PlanPeriod {
  const PlanPeriod({
    required this.id,
    required this.start,
    required this.end,
    required this.price,
    required this.tax,
    required this.total,
    required this.credit,
    required this.status,
    this.paidReference,
    this.voidReason,
    this.planName,
    this.customerName,
    this.customerEmail,
    this.subscriptionStatus,
  });
  final String id;
  final DateTime start, end;
  final Minor price, tax, total, credit;
  final PeriodStatus status;
  final String? paidReference, voidReason;
  final String? planName, customerName, customerEmail, subscriptionStatus;

  /// "Dec 5, 2026 to Jan 4, 2027"
  String get range => '${shortDate(start)} to ${shortDate(end)}';

  static PlanPeriod? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), start = _date(j['period_start']), end = _date(j['period_end']);
    final price = _int(j['price_minor']), tax = _int(j['tax_minor']), total = _int(j['total_minor']);
    final credit = _int(j['credit_minor']), status = PeriodStatus.fromDb(j['status']);
    if (id == null || start == null || end == null || price == null || tax == null || total == null) return null;
    if (credit == null || status == null || price + tax != total || end.isBefore(start)) return null;
    return PlanPeriod(
      id: id,
      start: start,
      end: end,
      price: price,
      tax: tax,
      total: total,
      credit: credit,
      status: status,
      paidReference: _str(j['paid_reference']),
      voidReason: _str(j['void_reason']),
      planName: _str(j['plan_name']),
      customerName: _str(j['customer_name']),
      customerEmail: _str(j['customer_email']),
      subscriptionStatus: _str(j['subscription_status']),
    );
  }

  static List<PlanPeriod> listFrom(Object? v) => _list(v, fromJson);
}

/// The customer's plan (the active one, or the last one that ended), with its latest months first.
class Subscription {
  const Subscription({
    required this.id,
    required this.active,
    required this.startedOn,
    required this.plan,
    required this.periods,
    this.cancelledReason,
  });
  final String id;
  final bool active;
  final DateTime startedOn;
  final PlanOffer plan;
  final List<PlanPeriod> periods;

  /// customer, unpaid or desk.
  final String? cancelledReason;

  PlanPeriod? get current => periods.isEmpty ? null : periods.first;

  /// Where the plan stands, in a sentence.
  String get statusText {
    if (!active) {
      return switch (cancelledReason) {
        'unpaid' => 'Ended: a month was not paid before the next one began.',
        'desk' => 'Ended by the CONCIERGE desk.',
        _ => 'Ended.',
      };
    }
    final c = current;
    if (c == null) return 'Starting.';
    if (c.status == PeriodStatus.due) {
      return 'This month (${c.range}) is waiting for payment: ${formatCad(c.total)}. Its ${formatCad(c.credit)} '
          'of credit arrives once the CONCIERGE desk records the payment.';
    }
    if (c.status == PeriodStatus.paid) {
      return 'This month is paid. The next one starts ${shortDate(c.end.add(const Duration(days: 1)))}.';
    }
    return 'This month is void.';
  }

  static Subscription? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), status = _str(j['status']), started = _date(j['started_on']);
    final plan = PlanOffer.fromJson(j['plan']);
    if (id == null || started == null || plan == null || (status != 'active' && status != 'cancelled')) return null;
    return Subscription(
      id: id,
      active: status == 'active',
      startedOn: started,
      plan: plan,
      periods: PlanPeriod.listFrom(j['periods']),
      cancelledReason: _str(j['cancelled_reason']),
    );
  }
}

class Wallet {
  const Wallet({
    required this.points,
    required this.pointsPerDollar,
    required this.pointsMultiplier,
    required this.redeemBlock,
    required this.redeemValue,
    required this.credit,
    required this.credits,
    required this.activity,
    required this.plans,
    this.plan,
  });
  final int points, pointsPerDollar, pointsMultiplier, redeemBlock;
  final Minor redeemValue, credit;
  final List<CreditLot> credits;
  final List<WalletActivity> activity;
  final Subscription? plan;
  final List<PlanOffer> plans;

  /// The most points that can be turned into credit now (whole blocks).
  int get redeemable => redeemBlock <= 0 ? 0 : points - points % redeemBlock;

  /// What [pts] points are worth as credit.
  Minor valueOf(int pts) => redeemBlock <= 0 ? 0 : pts ~/ redeemBlock * redeemValue;

  /// "1 point per dollar" / "2 points per dollar with your plan"
  String get earnRate {
    final n = pointsPerDollar * pointsMultiplier;
    return '$n ${n == 1 ? 'point' : 'points'} per dollar of each fare before tax'
        '${pointsMultiplier > 1 ? ' (${pointsMultiplier}x with your plan)' : ''}';
  }

  static Wallet? fromJson(Object? j) {
    if (j is! Map) return null;
    final points = _int(j['points']), per = _int(j['points_per_dollar']), mult = _int(j['points_multiplier']);
    final block = _int(j['redeem_block']), value = _int(j['redeem_value_minor']), credit = _int(j['credit_minor']);
    if (points == null || per == null || mult == null || block == null || value == null || credit == null) return null;
    final lots = _list(j['credits'], CreditLot.fromJson);
    // Lots that do not add up to the balance are a sign of a bad answer: nothing is shown rather than a wrong sum.
    if (lots.fold<int>(0, (s, l) => s + l.remaining) != credit) return null;
    return Wallet(
      points: points,
      pointsPerDollar: per,
      pointsMultiplier: mult,
      redeemBlock: block,
      redeemValue: value,
      credit: credit,
      credits: lots,
      activity: _list(j['activity'], WalletActivity.fromJson),
      plan: Subscription.fromJson(j['plan']),
      plans: PlanOffer.listFrom(j['plans']),
    );
  }
}

/// Why these points cannot be turned into credit (the database's words), or null.
String? redeemProblem(int points, Wallet w) {
  if (points <= 0 || w.redeemBlock <= 0 || points % w.redeemBlock != 0) {
    return 'Points are turned into credit in blocks of ${w.redeemBlock}.';
  }
  if (points > w.points) return 'You have ${w.points} points.';
  return null;
}

/// How much credit a ride may use: all of the wallet, up to the ride's total. Never on a business account.
Minor creditFor(Minor walletCredit, Minor rideTotal, {bool businessAccount = false}) =>
    businessAccount ? 0 : (walletCredit < rideTotal ? walletCredit : rideTotal);

// ---------------------------------------------------------------------------------------------------------------
// Weekly schedules
// ---------------------------------------------------------------------------------------------------------------

const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Days as ISO weekdays (1 Monday .. 7 Sunday, the same as Dart's DateTime.weekday and the database's isodow).
String weekdaysText(List<int> days) {
  final d = {...days}.toList()..sort();
  if (d.length == 7) return 'Every day';
  if (d.length == 5 && d.first == 1 && d.last == 5) return 'Weekdays';
  if (d.length == 2 && d.first == 6 && d.last == 7) return 'Weekends';
  return d.where((x) => x >= 1 && x <= 7).map((x) => _dayNames[x - 1]).join(', ');
}

/// "8:05 AM" from 8 and 5.
String clockText(int hour, int minute) {
  final h = hour % 12 == 0 ? 12 : hour % 12;
  return '$h:${minute.toString().padLeft(2, '0')} ${hour < 12 ? 'AM' : 'PM'}';
}

/// A weekly schedule as the customer fills it in: a trip from one place to another on the same days each week.
class ScheduleDraft {
  ScheduleDraft({
    this.category = Category.standard,
    this.pickup,
    this.dropoff,
    this.passengers = 1,
    this.bags = 0,
    Set<int>? weekdays,
    this.hour,
    this.minute = 0,
    this.startsOn,
    this.endsOn,
    this.businessAccountId,
    this.useCredit = false,
  }) : weekdays = weekdays ?? {};
  Category category;
  Place? pickup, dropoff;
  int passengers, bags;
  Set<int> weekdays;
  int? hour;
  int minute;
  DateTime? startsOn, endsOn;
  String? businessAccountId;
  bool useCredit;

  /// The trip to price. The price does not depend on the day or time; the database prices it two days ahead.
  BookingDraft quoteDraft(DateTime now) => BookingDraft(
    mode: BookingMode.reserve,
    kind: BookingKind.trip,
    category: category,
    pickup: pickup,
    dropoff: dropoff,
    pickupAt: now.add(const Duration(days: 2)),
    passengers: passengers,
    bags: bags,
  );

  /// What `save_schedule` takes: exactly these fields.
  Map<String, Object?> toJson() => {
    'category': category.db,
    'kind': 'trip',
    if (pickup != null) 'pickup': pickup!.toJson(),
    if (dropoff != null) 'dropoff': dropoff!.toJson(),
    'passengers': passengers,
    'bags': bags,
    'weekdays': ([...weekdays]..sort()),
    if (hour != null) 'time': '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
    if (startsOn != null) 'starts_on': isoDate(startsOn!),
    if (endsOn != null) 'ends_on': isoDate(endsOn!),
    if (businessAccountId != null) 'business_account': businessAccountId,
    'use_credit': businessAccountId == null && useCredit,
  };
}

/// What stops this schedule, in the database's words. Empty: it may be priced and set up.
List<String> scheduleProblems(ScheduleDraft d, DateTime today) {
  final trip = BookingDraft(
    kind: BookingKind.trip,
    category: d.category,
    pickup: d.pickup,
    dropoff: d.dropoff,
    passengers: d.passengers,
    bags: d.bags,
  );
  final out = bookingProblems(trip);
  if (d.weekdays.isEmpty) out.add('Choose at least one day.');
  if (d.hour == null) out.add('Choose the pickup time.');
  final start = d.startsOn, end = d.endsOn;
  if (start == null || start.isBefore(today)) {
    out.add('Choose when the schedule starts (today or later).');
  } else if (end != null && (end.isBefore(start) || end.difference(start).inDays > 366)) {
    out.add('The schedule must end after it starts, within a year.');
  }
  if (d.useCredit && d.businessAccountId != null) out.add('Wallet credit cannot be used on a business account.');
  return out;
}

/// One pickup of a schedule: a ride booked for it, or skipped with the reason.
class Occurrence {
  const Occurrence({required this.pickupAt, required this.booked, this.note, this.rideId, this.rideStatus});
  final DateTime pickupAt;
  final bool booked;
  final String? note, rideId;
  final RideStatus? rideStatus;

  /// The price went up since the schedule was agreed: accepting the new price books it again.
  bool get priceWentUp => !booked && (note?.startsWith('The price went up') ?? false);

  static Occurrence? fromJson(Object? j) {
    if (j is! Map) return null;
    final at = _time(j['pickup_at']), status = _str(j['status']);
    if (at == null || (status != 'booked' && status != 'skipped')) return null;
    return Occurrence(
      pickupAt: at,
      booked: status == 'booked',
      note: _str(j['note']),
      rideId: _str(j['ride_id']),
      rideStatus: RideStatus.fromDb(_str(j['ride_status'])),
    );
  }
}

enum ScheduleStatus {
  active('active', 'Active'),
  paused('paused', 'Paused'),
  ended('ended', 'Ended');

  const ScheduleStatus(this.db, this.label);
  final String db, label;
  static ScheduleStatus? fromDb(Object? v) {
    for (final s in values) {
      if (s.db == v) return s;
    }
    return null;
  }
}

class Schedule {
  const Schedule({
    required this.id,
    required this.status,
    required this.category,
    required this.pickup,
    required this.dropoff,
    required this.passengers,
    required this.bags,
    required this.weekdays,
    required this.hour,
    required this.minute,
    required this.startsOn,
    required this.useCredit,
    required this.agreedTotal,
    required this.occurrences,
    this.endsOn,
    this.businessAccountId,
    this.businessAccountName,
  });
  final String id;
  final ScheduleStatus status;
  final Category category;
  final Place pickup, dropoff;
  final int passengers, bags;
  final List<int> weekdays;
  final int hour, minute;
  final DateTime startsOn;
  final DateTime? endsOn;
  final bool useCredit;
  final Minor agreedTotal;
  final String? businessAccountId, businessAccountName;
  final List<Occurrence> occurrences;

  /// "Weekdays at 8:30 AM"
  String get when => '${weekdaysText(weekdays)} at ${clockText(hour, minute)}';

  String get route => '${pickup.label} to ${dropoff.label}';

  /// "From Dec 7, 2026" / "Dec 7, 2026 to Mar 31, 2027"
  String get dates =>
      endsOn == null ? 'From ${shortDate(startsOn)}' : '${shortDate(startsOn)} to ${shortDate(endsOn!)}';

  String get payment => businessAccountName != null
      ? 'Billed to $businessAccountName'
      : (useCredit ? 'Wallet credit first, then your card' : 'Your card');

  /// Some rides were skipped because the price went up: the customer may accept the new price.
  bool get needsReprice => status != ScheduleStatus.ended && occurrences.any((o) => o.priceWentUp);

  static Schedule? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), status = ScheduleStatus.fromDb(j['status']);
    final r = j['request'];
    if (id == null || status == null || r is! Map) return null;
    final category = Category.fromDb(r['category'] as String?);
    final pickup = placeFromJson(r['pickup']), dropoff = placeFromJson(r['dropoff']);
    final time = RegExp(r'^(\d\d):(\d\d)$').firstMatch(j['time'] is String ? j['time'] as String : '');
    final start = _date(j['starts_on']), total = _int(j['agreed_total_minor']);
    final days = [for (final d in (j['weekdays'] is List ? j['weekdays'] as List : const [])) ?_int(d)];
    if (category == null || pickup == null || dropoff == null || time == null || start == null || total == null) {
      return null;
    }
    if (days.isEmpty || days.any((d) => d < 1 || d > 7)) return null;
    final hour = int.parse(time.group(1)!), minute = int.parse(time.group(2)!);
    if (hour > 23 || minute > 59) return null;
    final acct = j['business_account'];
    return Schedule(
      id: id,
      status: status,
      category: category,
      pickup: pickup,
      dropoff: dropoff,
      passengers: _int(r['passengers']) ?? 1,
      bags: _int(r['bags']) ?? 0,
      weekdays: days,
      hour: hour,
      minute: minute,
      startsOn: start,
      endsOn: _date(j['ends_on']),
      useCredit: _bool(j['use_credit']) ?? false,
      agreedTotal: total,
      businessAccountId: acct is Map ? _str(acct['id']) : null,
      businessAccountName: acct is Map ? _str(acct['name']) : null,
      occurrences: _list(j['occurrences'], Occurrence.fromJson),
    );
  }

  static List<Schedule> listFrom(Object? v) => _list(v, fromJson);
}

// ---------------------------------------------------------------------------------------------------------------
// The desk's forms
// ---------------------------------------------------------------------------------------------------------------

/// What stops this plan from being saved, in the database's words (`admin_save_plan`), or null.
String? planFormProblem({
  required String name,
  required String description,
  required String price,
  required String credit,
  required String days,
  required String multiplier,
}) {
  final n = name.trim().length;
  if (n < 2 || n > 60) return 'Name the plan (2 to 60 characters).';
  if (description.length > 300) return 'Keep the description under 300 characters.';
  final p = parseMinor(price);
  if (p == null || p < 100 || p > 10000000) return 'The monthly price must be between \$1 and \$100,000.';
  final c = parseMinor(credit);
  if (c == null || c < 100 || c > 20000000) return 'The monthly credit must be between \$1 and \$200,000.';
  final d = int.tryParse(days.trim());
  if (d == null || d < 30 || d > 365) return 'Plan credit lasts 30 to 365 days.';
  final m = int.tryParse(multiplier.trim());
  if (m == null || m < 1 || m > 5) return 'Points multiplier: 1 to 5.';
  return null;
}

/// What `admin_save_plan` takes: exactly these fields.
Map<String, Object?> deskPlanJson({
  String? id,
  required String name,
  required String description,
  required Minor price,
  required Minor credit,
  required int days,
  required int multiplier,
  required bool active,
}) => {
  'id': ?id,
  'name': name.trim(),
  'description': description.trim(),
  'price_minor': price,
  'credit_minor': credit,
  'credit_valid_days': days,
  'points_multiplier': multiplier,
  'active': active,
};

/// What stops goodwill credit from being given, in the database's words (`admin_grant_credit`), or null.
String? grantCreditProblem(String amount, String note, String days) {
  final a = parseMinor(amount);
  if (a == null || a < 100 || a > 10000000) return 'Credit must be between \$1 and \$100,000.';
  final n = note.trim().length;
  if (n < 3 || n > 300) return 'Say what the credit is for (the customer sees this).';
  final d = int.tryParse(days.trim());
  if (d == null || d < 1 || d > 1095) return 'Credit lasts 1 to 1,095 days.';
  return null;
}
