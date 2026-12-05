import 'dart:io';

import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

const york = Place('Yorkville Avenue', '100 Yorkville Ave', 43.67, -79.39);
const pearson = Place('Pearson T3', '6301 Silver Dart Dr', 43.68, -79.61);

Map<String, Object?> planRow({String id = 'p1', int price = 50000, int tax = 6500, int? total, bool active = true}) => {
  'id': id,
  'name': 'Signature',
  'description': 'CA\$600 of rides each month.',
  'price_minor': price,
  'tax_minor': tax,
  'total_minor': total ?? price + tax,
  'credit_minor': 60000,
  'credit_valid_days': 60,
  'points_multiplier': 2,
  'active': active,
};

Map<String, Object?> periodRow({String status = 'due', String start = '2026-12-05', String end = '2027-01-04'}) => {
  'id': 'm1',
  'period_start': start,
  'period_end': end,
  'price_minor': 50000,
  'tax_minor': 6500,
  'total_minor': 56500,
  'credit_minor': 60000,
  'status': status,
  'paid_reference': status == 'paid' ? 'E-TRANSFER 4411' : null,
  'void_reason': null,
};

Map<String, Object?> walletRow({List<Object?>? credits, int credit = 7500, Object? plan}) => {
  'points': 1250,
  'points_per_dollar': 1,
  'points_multiplier': 1,
  'redeem_block': 500,
  'redeem_value_minor': 2500,
  'credit_minor': credit,
  'credits':
      credits ??
      [
        {
          'id': 'c1',
          'source': 'points',
          'amount_minor': 5000,
          'remaining_minor': 5000,
          'expires_at': '2027-12-06T05:00:00Z',
          'note': null,
          'created_at': '2026-12-05T20:00:00Z',
        },
        {
          'id': 'c2',
          'source': 'desk',
          'amount_minor': 3000,
          'remaining_minor': 2500,
          'expires_at': null,
          'note': 'Sorry about the wait on Friday.',
          'created_at': '2026-12-01T20:00:00Z',
        },
      ],
  'activity': [
    {'at': '2026-12-05T20:00:00Z', 'kind': 'credit', 'amount': 5000, 'label': 'From points'},
    {'at': '2026-12-05T19:59:00Z', 'kind': 'points', 'amount': -1000, 'label': 'Turned into credit'},
    {'at': '2026-12-04T19:00:00Z', 'kind': 'credit', 'amount': -500, 'label': 'Ride on Dec 4'},
    {'at': 'not a time', 'kind': 'credit', 'amount': 1, 'label': 'Dropped'},
    {'at': '2026-12-03T19:00:00Z', 'kind': 'stars', 'amount': 1, 'label': 'Dropped'},
  ],
  'plan': plan,
  'plans': [planRow(), planRow(id: 'bad', total: 1)],
};

Map<String, Object?> scheduleRow({List<Object?>? occurrences, String status = 'active', Object? weekdays}) => {
  'id': 's1',
  'status': status,
  'request': {
    'category': 'black_suv',
    'kind': 'trip',
    'pickup': york.toJson(),
    'dropoff': pearson.toJson(),
    'passengers': 2,
    'bags': 1,
  },
  'weekdays': weekdays ?? [1, 2, 3, 4, 5],
  'time': '08:30',
  'starts_on': '2026-12-07',
  'ends_on': null,
  'use_credit': true,
  'agreed_total_minor': 14922,
  'business_account': null,
  'occurrences':
      occurrences ??
      [
        {
          'pickup_at': '2026-12-07T13:30:00Z',
          'status': 'booked',
          'note': null,
          'ride_id': 'r1',
          'ride_status': 'searching',
        },
        {
          'pickup_at': '2026-12-08T13:30:00Z',
          'status': 'skipped',
          'note': 'The price went up to CA\$160.00. Open the schedule to accept it.',
          'ride_id': null,
          'ride_status': null,
        },
      ],
};

void main() {
  group('wallet', () {
    test('reads points, credit lots, activity and plans', () {
      final w = Wallet.fromJson(walletRow())!;
      expect(w.points, 1250);
      expect(w.credit, 7500);
      expect(w.credits.map((c) => c.label), ['From points', 'Sorry about the wait on Friday.']);
      expect(w.credits.last.expiresAt, isNull);
      expect(w.activity.map((a) => a.amountText), ['+CA\$50.00', '-1,000 points', '-CA\$5.00']);
      expect(w.plans.map((p) => p.id), ['p1'], reason: 'a plan whose price and tax do not add up is dropped');
      expect(w.plan, isNull);
      expect(w.earnRate, '1 point per dollar of each fare before tax');
    });

    test('lots that do not add up to the balance: nothing is shown', () {
      expect(Wallet.fromJson(walletRow(credit: 9999)), isNull);
      expect(Wallet.fromJson(walletRow(credits: [], credit: 0))!.credit, 0);
      expect(Wallet.fromJson({'points': 1}), isNull);
    });

    test('a lot with more left than it started with is dropped', () {
      expect(
        CreditLot.fromJson({
          'id': 'c',
          'source': 'desk',
          'amount_minor': 100,
          'remaining_minor': 200,
          'created_at': '2026-12-05T20:00:00Z',
        }),
        isNull,
      );
      expect(
        CreditLot.fromJson({
          'id': 'c',
          'source': 'gift',
          'amount_minor': 100,
          'remaining_minor': 100,
          'created_at': '2026-12-05T20:00:00Z',
        }),
        isNull,
      );
    });

    test('redeeming: whole blocks only, never more than held', () {
      final w = Wallet.fromJson(walletRow())!;
      expect(w.redeemable, 1000);
      expect(w.valueOf(1000), 5000);
      expect(w.valueOf(999), 2500);
      expect(redeemProblem(1000, w), isNull);
      expect(redeemProblem(0, w), 'Points are turned into credit in blocks of 500.');
      expect(redeemProblem(750, w), 'Points are turned into credit in blocks of 500.');
      expect(redeemProblem(1500, w), 'You have 1250 points.');
    });

    test('credit on a ride: up to the total, never on a business account', () {
      expect(creditFor(7500, 4000), 4000);
      expect(creditFor(2500, 4000), 2500);
      expect(creditFor(7500, 4000, businessAccount: true), 0);
    });

    test('the credit chosen is sent with the booking, never with a business account', () {
      final d = BookingDraft(pickup: york, dropoff: pearson, creditMinor: 4000);
      expect(draftToJson(d)['credit_minor'], 4000);
      d.creditMinor = 0;
      expect(draftToJson(d).containsKey('credit_minor'), isFalse);
      d
        ..creditMinor = 4000
        ..businessAccountId = 'a1';
      expect(draftToJson(d).containsKey('credit_minor'), isFalse);
    });

    test('a ride says how much credit it used', () {
      final row = {
        'id': 'r1',
        'side': 'customer',
        'status': 'searching',
        'category': 'black_suv',
        'kind': 'trip',
        'mode': 'reserve',
        'pickup': york.toJson(),
        'dropoff': pearson.toJson(),
        'pickup_at': '2026-12-07T13:30:00Z',
        'total_minor': 14922,
        'lines': [],
        'events': [],
      };
      expect(RideDetail.fromJson(row)!.creditUsed, 0);
      expect(RideDetail.fromJson({...row, 'credit_used_minor': 4000})!.creditUsed, 4000);
    });
  });

  group('plans', () {
    test('an offer in words', () {
      final p = PlanOffer.fromJson(planRow())!;
      expect(p.priceText, 'CA\$565.00 a month (CA\$500.00 + tax)');
      expect(p.summary, 'CA\$600.00 of rides each month, usable for 60 days · 2x points');
    });

    test('a month waiting for payment, paid, ended', () {
      Subscription sub(String status, String period, {String? reason}) => Subscription.fromJson({
        'id': 'sub1',
        'status': status,
        'started_on': '2026-12-05',
        'cancelled_reason': reason,
        'plan': planRow(),
        'periods': [periodRow(status: period)],
      })!;
      expect(
        sub('active', 'due').statusText,
        'This month (Dec 5, 2026 to Jan 4, 2027) is waiting for payment: CA\$565.00. Its CA\$600.00 of credit '
        'arrives once the CONCIERGE desk records the payment.',
      );
      expect(sub('active', 'paid').statusText, 'This month is paid. The next one starts Jan 5, 2027.');
      expect(
        sub('cancelled', 'void', reason: 'unpaid').statusText,
        'Ended: a month was not paid before the next one began.',
      );
      expect(sub('cancelled', 'void', reason: 'customer').statusText, 'Ended.');
      expect(sub('cancelled', 'paid', reason: 'desk').statusText, 'Ended by the CONCIERGE desk.');
    });

    test('a month that does not add up is dropped', () {
      expect(PlanPeriod.fromJson({...periodRow(), 'total_minor': 1}), isNull);
      expect(PlanPeriod.fromJson({...periodRow(), 'status': 'late'}), isNull);
      expect(PlanPeriod.fromJson(periodRow(start: '2027-01-04', end: '2026-12-05')), isNull);
      expect(PlanPeriod.fromJson(periodRow())!.range, 'Dec 5, 2026 to Jan 4, 2027');
    });
  });

  group('schedules', () {
    test('reads a schedule and what it booked or skipped', () {
      final s = Schedule.fromJson(scheduleRow())!;
      expect(s.when, 'Weekdays at 8:30 AM');
      expect(s.route, 'Yorkville Avenue to Pearson T3');
      expect(s.dates, 'From Dec 7, 2026');
      expect(s.payment, 'Wallet credit first, then your card');
      expect(s.occurrences.first.rideStatus, RideStatus.searching);
      expect(s.needsReprice, isTrue);
      expect(Schedule.fromJson(scheduleRow(status: 'ended'))!.needsReprice, isFalse);
      expect(Schedule.fromJson(scheduleRow(occurrences: []))!.needsReprice, isFalse);
    });

    test('a schedule that cannot be trusted is dropped', () {
      expect(Schedule.fromJson(scheduleRow(weekdays: [0, 1])), isNull);
      expect(Schedule.fromJson(scheduleRow(weekdays: [])), isNull);
      expect(Schedule.fromJson({...scheduleRow(), 'time': '25:00'}), isNull);
      expect(Schedule.fromJson({...scheduleRow(), 'status': 'stopped'}), isNull);
      expect(Schedule.listFrom([scheduleRow(), 'x', null]).length, 1);
    });

    test('days and times in words', () {
      expect(weekdaysText([1, 2, 3, 4, 5, 6, 7]), 'Every day');
      expect(weekdaysText([6, 7]), 'Weekends');
      expect(weekdaysText([5, 1, 3]), 'Mon, Wed, Fri');
      expect(clockText(0, 5), '12:05 AM');
      expect(clockText(12, 0), '12:00 PM');
      expect(clockText(17, 45), '5:45 PM');
    });

    test('the form says what is missing, in the database\'s words', () {
      final today = DateTime(2026, 12, 5);
      final d = ScheduleDraft();
      expect(scheduleProblems(d, today), [
        'Choose a pickup.',
        'Choose a destination.',
        'Choose at least one day.',
        'Choose the pickup time.',
        'Choose when the schedule starts (today or later).',
      ]);
      d
        ..pickup = york
        ..dropoff = pearson
        ..weekdays = {1, 3}
        ..hour = 8
        ..startsOn = today;
      expect(scheduleProblems(d, today), isEmpty);
      d.startsOn = DateTime(2026, 12, 4);
      expect(scheduleProblems(d, today), ['Choose when the schedule starts (today or later).']);
      d
        ..startsOn = today
        ..endsOn = DateTime(2026, 12, 4);
      expect(scheduleProblems(d, today), ['The schedule must end after it starts, within a year.']);
      d.endsOn = DateTime(2027, 12, 7);
      expect(scheduleProblems(d, today), ['The schedule must end after it starts, within a year.']);
      d.endsOn = DateTime(2027, 12, 6);
      expect(scheduleProblems(d, today), isEmpty);
      d
        ..useCredit = true
        ..businessAccountId = 'a1';
      expect(scheduleProblems(d, today), ['Wallet credit cannot be used on a business account.']);
    });

    test('what is sent: only the fields save_schedule takes', () {
      final d = ScheduleDraft(
        category: Category.blackSuv,
        pickup: york,
        dropoff: pearson,
        weekdays: {5, 1},
        hour: 8,
        minute: 5,
        startsOn: DateTime(2026, 12, 7),
        useCredit: true,
      );
      final j = d.toJson();
      expect(j['weekdays'], [1, 5]);
      expect(j['time'], '08:05');
      expect(j['starts_on'], '2026-12-07');
      expect(j['use_credit'], true);
      expect(j.containsKey('ends_on'), isFalse);
      d.businessAccountId = 'a1';
      expect(d.toJson()['use_credit'], false, reason: 'never credit on a business account');
      final q = d.quoteDraft(DateTime.utc(2026, 12, 5, 20));
      expect(q.mode, BookingMode.reserve);
      expect(q.pickupAt, DateTime.utc(2026, 12, 7, 20));
    });
  });

  group('the desk\'s forms', () {
    String? plan({
      String name = 'Signature',
      String price = '500',
      String credit = '600',
      String days = '60',
      String mult = '2',
      String description = '',
    }) => planFormProblem(
      name: name,
      description: description,
      price: price,
      credit: credit,
      days: days,
      multiplier: mult,
    );
    test('a plan', () {
      expect(plan(), isNull);
      expect(plan(name: ' S '), 'Name the plan (2 to 60 characters).');
      expect(plan(name: 'x' * 61), 'Name the plan (2 to 60 characters).');
      expect(plan(description: 'x' * 301), 'Keep the description under 300 characters.');
      expect(plan(price: '0.99'), 'The monthly price must be between \$1 and \$100,000.');
      expect(plan(price: '100000.01'), 'The monthly price must be between \$1 and \$100,000.');
      expect(plan(price: '100000'), isNull);
      expect(plan(credit: 'abc'), 'The monthly credit must be between \$1 and \$200,000.');
      expect(plan(credit: '200000'), isNull);
      expect(plan(days: '29'), 'Plan credit lasts 30 to 365 days.');
      expect(plan(days: '365'), isNull);
      expect(plan(mult: '0'), 'Points multiplier: 1 to 5.');
      expect(plan(mult: '5'), isNull);
      final j = deskPlanJson(
        name: ' Signature ',
        description: '',
        price: 50000,
        credit: 60000,
        days: 60,
        multiplier: 2,
        active: true,
      );
      expect(j.containsKey('id'), isFalse);
      expect(j['name'], 'Signature');
      expect(
        deskPlanJson(
          id: 'p1',
          name: 'S',
          description: '',
          price: 1,
          credit: 1,
          days: 30,
          multiplier: 1,
          active: false,
        )['id'],
        'p1',
      );
    });
    test('goodwill credit', () {
      expect(grantCreditProblem('40', 'Late pickup.', '365'), isNull);
      expect(grantCreditProblem('0.99', 'Late pickup.', '365'), 'Credit must be between \$1 and \$100,000.');
      expect(grantCreditProblem('100000', 'Late pickup.', '365'), isNull);
      expect(grantCreditProblem('40', ' ok ', '365'), 'Say what the credit is for (the customer sees this).');
      expect(grantCreditProblem('40', 'Late pickup.', '0'), 'Credit lasts 1 to 1,095 days.');
      expect(grantCreditProblem('40', 'Late pickup.', '1095'), isNull);
    });
  });

  group('the same as the database', () {
    final sql = File('../../supabase/migrations/20261208100000_wallet.sql').readAsStringSync();
    test('fields, states and sentences', () {
      final whitelist = RegExp(
        r"function public\.save_schedule.*?if k not in \(([^)]*)\)",
        dotAll: true,
      ).firstMatch(sql)!.group(1)!;
      final allowed = RegExp(r"'(\w+)'").allMatches(whitelist).map((m) => m.group(1)).toSet();
      final d = ScheduleDraft(
        pickup: york,
        dropoff: pearson,
        weekdays: {1},
        hour: 8,
        startsOn: DateTime(2026, 12, 7),
        endsOn: DateTime(2027, 1, 7),
        businessAccountId: 'a1',
      );
      expect(allowed, containsAll(d.toJson().keys));
      final planFields = RegExp(
        r"function public\.admin_save_plan.*?if k not in \(([^)]*)\)",
        dotAll: true,
      ).firstMatch(sql)!.group(1)!;
      expect(
        RegExp(r"'(\w+)'").allMatches(planFields).map((m) => m.group(1)).toSet(),
        deskPlanJson(
          id: 'p',
          name: 'n',
          description: '',
          price: 1,
          credit: 1,
          days: 30,
          multiplier: 1,
          active: true,
        ).keys.toSet(),
      );
      expect(sql, contains("status in (${PeriodStatus.values.map((s) => "'${s.db}'").join(', ')})"));
      expect(sql, contains("status in (${ScheduleStatus.values.map((s) => "'${s.db}'").join(', ')})"));
      expect(sql, contains("source in ('plan', 'points', 'desk')"));
      for (final s in [
        'Choose at least one day.',
        'Choose the pickup time.',
        'Choose when the schedule starts (today or later).',
        'The schedule must end after it starts, within a year.',
        'Wallet credit cannot be used on a business account.',
        'Points are turned into credit in blocks of %.',
        'You have % points.',
        "'The price went up to %s. Open the schedule to accept it.'",
        "when 'plan' then 'Plan credit' when 'points' then 'From points'",
        "coalesce(c.note, 'From the CONCIERGE desk')",
        'v_end > v_start + 366',
        'extract(isodow from d)',
        'Name the plan (2 to 60 characters).',
        'Keep the description under 300 characters.',
        r"The monthly price must be between $1 and $100,000.",
        r"The monthly credit must be between $1 and $200,000.",
        'Plan credit lasts 30 to 365 days.',
        'Points multiplier: 1 to 5.',
        'v_price not between 100 and 10000000',
        'v_credit not between 100 and 20000000',
        'v_days not between 30 and 365',
        'v_mult not between 1 and 5',
        r"Credit must be between $1 and $100,000.",
        'Say what the credit is for (the customer sees this).',
        'Credit lasts 1 to 1,095 days.',
        'p_amount_minor not between 100 and 10000000',
        'not between 3 and 300',
        'p_valid_days not between 1 and 1095',
      ]) {
        expect(sql, contains(s), reason: s);
      }
    });
  });
}
