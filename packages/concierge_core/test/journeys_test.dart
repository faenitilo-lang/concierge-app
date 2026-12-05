import 'dart:io';

import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

final now = DateTime.utc(2026, 12, 5, 20);
const york = Place('Yorkville Avenue', '100 Yorkville Ave', 43.67, -79.39);

Map<String, Object?> quoteRow({String id = 'q1', String status = 'open', int total = 192100}) => {
  'id': id,
  'category': 'black_suv',
  'lines': [
    {'label': 'Two Black SUVs, 6 hours', 'amount_minor': 170000, 'kind': 'service'},
    {'label': 'HST 13%', 'amount_minor': 22100, 'kind': 'tax'},
  ],
  'subtotal_minor': 170000,
  'tax_minor': 22100,
  'total_minor': total,
  'cancel_fee_minor': 50000,
  'free_cancel_hours': 72,
  'valid_until': '2026-12-12T20:00:00Z',
  'status': status,
};

Map<String, Object?> journeyRow({List<Object?>? quotes}) => {
  'id': 'j1',
  'occasion': 'wedding',
  'status': 'quoted',
  'pickup': york.toJson(),
  'starts_at': '2026-12-20T15:00:00Z',
  'passengers': 8,
  'bags': 2,
  'vehicles': 2,
  'notes': 'Two black SUVs for the bridal party.',
  'business_account': {'id': 'a1', 'name': 'Northwind Capital'},
  'quotes': quotes ?? [quoteRow()],
};

JourneyDraft good() => JourneyDraft(
  occasion: Occasion.wedding,
  pickup: york,
  startsAt: now.add(const Duration(days: 3)),
  passengers: 8,
  notes: 'Two black SUVs for the bridal party.',
);

void main() {
  group('reading', () {
    test('a journey with its quote', () {
      final j = Journey.fromJson(journeyRow())!;
      expect(j.status, JourneyStatus.quoted);
      expect(j.accountName, 'Northwind Capital');
      expect(j.quotes.single.total, 192100);
      expect(
        j.quotes.single.cancelTerms,
        'Free cancellation until 72 hours before the journey; after that, ${formatCad(50000)}.',
      );
      expect(j.title, 'Wedding · from Yorkville Avenue');
    });

    test('a quote whose lines do not add up is not shown; an unknown status is not guessed', () {
      expect(JourneyQuote.fromJson(quoteRow(total: 192000)), isNull);
      expect(Journey.fromJson(journeyRow()..['status'] = 'pending'), isNull);
      expect(Journey.fromJson(journeyRow()..['occasion'] = 'party'), isNull);
    });

    test('only an open quote can be accepted', () {
      for (final (s, ok) in [('open', true), ('expired', false), ('accepted', false), ('superseded', false)]) {
        expect(JourneyQuote.fromJson(quoteRow(status: s))!.canAccept, ok, reason: s);
      }
    });

    test('an invoice whose lines do not add up is dropped', () {
      Map<String, Object?> inv(int sub) => {
        'id': 'i1',
        'number': 'CNC-2026-0001',
        'period_start': '2026-11-01',
        'period_end': '2026-11-30',
        'lines': [
          {'label': 'Ride', 'amount_minor': 10000, 'tax_minor': 1300},
          {'label': 'Cancellation fee', 'amount_minor': 2500, 'tax_minor': 0},
        ],
        'subtotal_minor': sub,
        'tax_minor': 1300,
        'total_minor': sub + 1300,
        'status': 'issued',
        'due_on': '2026-12-30',
      };
      expect(Invoice.fromJson(inv(12500))!.statusLabel, 'Due');
      expect(Invoice.fromJson(inv(12000)), isNull);
    });

    test('accounts: only admin and booker roles', () {
      expect(
        BusinessAccountSummary.fromJson({'id': 'a', 'name': 'N', 'status': 'active', 'role': 'admin'})!.isAdmin,
        isTrue,
      );
      expect(BusinessAccountSummary.fromJson({'id': 'a', 'name': 'N', 'status': 'active', 'role': 'owner'}), isNull);
    });
  });

  group('checks before sending', () {
    test('a good draft passes and is sent as the database reads it', () {
      final d = good()..businessAccountId = 'a1';
      expect(journeyProblem(d, now: now), isNull);
      expect(d.toJson()['occasion'], 'wedding');
      expect(d.toJson()['business_account'], 'a1');
      expect(d.toJson().containsKey('dropoff'), isFalse);
    });

    test('each problem, first one only', () {
      expect(journeyProblem(good()..occasion = null, now: now), 'Choose the occasion.');
      expect(journeyProblem(good()..pickup = null, now: now), 'Choose where the journey starts.');
      expect(journeyProblem(good()..startsAt = null, now: now), 'Choose the date and time.');
      expect(
        journeyProblem(good()..startsAt = now.add(const Duration(hours: 23)), now: now),
        'Bespoke journeys are arranged at least 24 hours ahead. For sooner, book a ride.',
      );
      expect(journeyProblem(good()..startsAt = now.add(const Duration(hours: 24)), now: now), isNull);
      expect(
        journeyProblem(good()..startsAt = now.add(const Duration(days: 366)), now: now),
        'Choose a date within the next year.',
      );
      final d = good();
      expect(journeyProblem(d..endsAt = d.startsAt, now: now), 'The journey must end after it starts, within 14 days.');
      expect(journeyProblem(d..endsAt = d.startsAt!.add(const Duration(days: 14)), now: now), isNull);
      expect(
        journeyProblem(d..endsAt = d.startsAt!.add(const Duration(days: 14, minutes: 1)), now: now),
        'The journey must end after it starts, within 14 days.',
      );
      expect(journeyProblem(good()..passengers = 0, now: now), 'Passengers: 1 to 60.');
      expect(journeyProblem(good()..bags = 61, now: now), 'Bags: 0 to 60.');
      expect(journeyProblem(good()..vehicles = 21, now: now), 'Cars: 1 to 20.');
      expect(
        journeyProblem(good()..notes = ' too short ', now: now),
        'Tell us about the journey in a few words (up to 1,000 characters).',
      );
    });

    test('a business application', () {
      expect(businessApplicationProblem('Northwind', 'ap@northwind.test', ''), isNull);
      expect(businessApplicationProblem('N', 'ap@northwind.test', ''), 'Enter the company name (2 to 120 characters).');
      expect(businessApplicationProblem('Northwind', 'ap@', ''), 'Enter the email invoices go to.');
      expect(businessApplicationProblem('Northwind', 'ap@northwind.test', 'x' * 31), 'Check the tax number.');
    });

    test('the desk\'s quote', () {
      String? check({List<QuoteLineDraft>? lines, int? days = 7, int? fee = 0, int? hours = 72}) => deskQuoteProblem(
        category: Category.blackSuv,
        lines: lines ?? [QuoteLineDraft('SUV', 10000)],
        validDays: days,
        cancelFee: fee,
        freeCancelHours: hours,
        taxBps: 1300,
      );
      expect(check(), isNull);
      expect(check(lines: []), 'Add 1 to 12 lines.');
      expect(check(lines: [QuoteLineDraft('', 100)]), 'Each line needs a description and an amount.');
      expect(check(lines: [QuoteLineDraft('Free', 0)]), 'The quote must be more than \$0.');
      expect(check(days: 31), 'A quote is valid for 1 to 30 days.');
      expect(check(fee: 11300), isNull);
      expect(check(fee: 11301), 'The cancellation fee must be between \$0 and the quote\'s total.');
      expect(check(hours: 721), 'Free cancellation: 0 to 720 hours before the journey.');
    });
  });

  test('a ride billed to an account is sent with it', () {
    final d = BookingDraft(pickup: york, dropoff: york, businessAccountId: 'a1');
    expect(draftToJson(d)['business_account'], 'a1');
    expect(draftToJson(BookingDraft(pickup: york)).containsKey('business_account'), isFalse);
  });

  group('agrees with the database', () {
    final sql = File('../../supabase/migrations/20261207100000_journeys_business.sql').readAsStringSync();
    test('every sentence the app says first is the database\'s', () {
      for (final s in [
        'Choose the occasion.',
        'Choose where the journey starts.',
        'Choose the date and time.',
        'Bespoke journeys are arranged at least 24 hours ahead. For sooner, book a ride.',
        'Choose a date within the next year.',
        'The journey must end after it starts, within 14 days.',
        'Passengers: 1 to 60.',
        'Bags: 0 to 60.',
        'Cars: 1 to 20.',
        'Tell us about the journey in a few words (up to 1,000 characters).',
        'Enter the company name (2 to 120 characters).',
        'Enter the email invoices go to.',
        'Check the tax number.',
        'Add 1 to 12 lines.',
        'Each line needs a description and an amount.',
        r'The quote must be more than $0.',
        'A quote is valid for 1 to 30 days.',
        r"The cancellation fee must be between $0 and the quote''s total.",
        'Free cancellation: 0 to 720 hours before the journey.',
      ]) {
        expect(sql, contains(s), reason: s);
      }
    });

    test('the desk\'s quote sends only what admin_quote_journey accepts', () {
      final m = RegExp(
        r"if k not in \(([^)]*)\) then",
      ).firstMatch(sql.substring(sql.indexOf('function public.admin_quote_journey')))!;
      final allowed = RegExp(r"'(\w+)'").allMatches(m.group(1)!).map((x) => x.group(1)).toSet();
      final sent = deskQuoteJson(
        category: Category.blackSuv,
        lines: [QuoteLineDraft(' SUV ', 100)],
        validDays: 7,
        cancelFee: 0,
        freeCancelHours: 72,
        note: 'Includes gratuity.',
      );
      expect(allowed.containsAll(sent.keys), isTrue, reason: '${sent.keys} vs $allowed');
      expect(sent['lines'], [
        {'label': 'SUV', 'amount_minor': 100},
      ]);
      expect(
        deskQuoteJson(
          category: Category.blackSuv,
          lines: [],
          validDays: 7,
          cancelFee: 0,
          freeCancelHours: 0,
          note: '  ',
        ).containsKey('note'),
        isFalse,
      );
    });

    test('occasions, statuses and the notice', () {
      expect(sql, contains("occasion in (${Occasion.values.map((o) => "'${o.db}'").join(', ')})"));
      expect(sql, contains("status in (${JourneyStatus.values.map((s) => "'${s.db}'").join(', ')})"));
      expect(sql, contains("status in (${AccountStatus.values.map((s) => "'${s.db}'").join(', ')})"));
      expect(sql, contains("now() + interval '${journeyNotice.inHours} hours'"));
    });
  });
}
