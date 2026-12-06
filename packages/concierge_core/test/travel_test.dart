import 'dart:io';

import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

Map<String, Object?> listingRow({String kind = 'villa', bool active = true, bool hidden = false,
        List<String> missing = const [], int? pct}) =>
    {
      'id': 'l1',
      'kind': kind,
      'kind_label': 'Villa',
      'unit': kind == 'yacht' ? 'hour' : 'night',
      'title': 'Lakeside villa',
      'description': 'Four bedrooms on the water.',
      'area': 'Muskoka, Ontario',
      'max_guests': 8,
      'bedrooms': 4,
      'price_minor': 80000,
      'fee_minor': 25000,
      'min_units': 2,
      'notice_hours': 48,
      'free_cancel_days': 7,
      'late_cancel_percent': pct ?? 50,
      'cancel_terms': 'Free to cancel until 7 days before it starts; after that 50% of the total is kept.',
      'host_name': 'Vale Villas',
      'active': active,
      'hidden_by_desk': hidden,
      'hidden_note': hidden ? 'Add the real number of bedrooms.' : null,
      'missing': missing,
    };

List<Map<String, Object?>> stayLines({int nights = 3}) => [
      {'label': '$nights nights × CA\$800.00', 'amount_minor': 80000 * nights, 'kind': 'price'},
      {'label': 'Cleaning', 'amount_minor': 25000, 'kind': 'fee'},
      {'label': 'HST 13%', 'amount_minor': taxOn(80000 * nights + 25000, 1300), 'kind': 'tax'},
    ];

Map<String, Object?> bookingRow({String status = 'requested', String? cancelledBy, String? cancelReason,
        String? declineReason, int? total, int? charged, bool yacht = false}) =>
    {
      'id': 'b1',
      'listing_id': 'l1',
      'kind': yacht ? 'yacht' : 'villa',
      'title': yacht ? 'Harbour cruiser' : 'Lakeside villa',
      'area': 'Muskoka, Ontario',
      'host_name': 'Vale Villas',
      'check_in': yacht ? null : '2026-12-18',
      'check_out': yacht ? null : '2026-12-21',
      'starts_at': yacht ? '2026-12-12T19:00:00Z' : '2026-12-18T20:00:00Z',
      'ends_at': yacht ? '2026-12-12T23:00:00Z' : '2026-12-21T16:00:00Z',
      'units': yacht ? 4 : 3,
      'guests': 2,
      'lines': stayLines(),
      'subtotal_minor': 265000,
      'tax_minor': 34450,
      'total_minor': total ?? 299450,
      'status': status,
      'respond_by': '2026-12-06T20:00:00Z',
      'decline_reason': declineReason,
      'cancelled_by': cancelledBy,
      'cancel_reason': cancelReason,
      'cancellation_charged_minor': charged,
      'can_cancel': true,
      'cancel_fee_minor': 0,
      'cancel_message': 'Nothing is booked yet, so cancelling is free.',
    };

void main() {
  group('places', () {
    test('a listing is read, with its price and summary', () {
      final l = Listing.fromJson({...listingRow(), 'taken_days': [
        {'first_day': '2026-12-18', 'last_day': '2026-12-20'},
        {'first_day': '2026-12-31', 'last_day': '2026-12-30'},
      ]})!;
      expect(l.priceText, 'CA\$800.00 a night');
      expect(l.summary, 'Up to 8 guests · 4 bedrooms · 2 nights or more');
      expect(l.live, isTrue);
      expect(l.standing, 'Shown to guests.');
      expect(l.takenDays.single.text, 'Fri, Dec 18 to Sun, Dec 20', reason: 'a range ending before it starts is dropped');
      expect(l.isTaken(DateTime(2026, 12, 20)), isTrue);
      expect(l.isTaken(DateTime(2026, 12, 21)), isFalse);
    });

    test('a yacht is priced by the hour and counted in cabins', () {
      final l = Listing.fromJson({...listingRow(kind: 'yacht'), 'bedrooms': 1, 'min_units': 3, 'max_guests': 1})!;
      expect(l.priceText, 'CA\$800.00 an hour');
      expect(l.summary, 'Up to 1 guest · 1 cabin · 3 hours or more');
      expect(l.kind.isCharter, isTrue);
      expect(l.kind.feeLabel, 'Crew and fuel');
    });

    test('where a listing stands for its host', () {
      expect(Listing.fromJson(listingRow(hidden: true))!.standing, 'Hidden by the desk: Add the real number of bedrooms.');
      expect(Listing.fromJson(listingRow(active: false))!.standing, 'Switched off: guests do not see it.');
      expect(Listing.fromJson(listingRow(missing: ['Vessel papers']))!.standing, 'Not shown yet: Vessel papers needed.');
      expect(Listing.fromJson(listingRow(missing: ['Vessel papers']))!.live, isFalse);
    });

    test('rows that cannot be trusted are dropped', () {
      expect(Listing.fromJson({...listingRow(), 'kind': 'castle'}), isNull);
      expect(Listing.fromJson({...listingRow(), 'price_minor': -1}), isNull);
      expect(Listing.fromJson(listingRow(pct: 101)), isNull);
      expect(Listing.fromJson({...listingRow(), 'max_guests': 0}), isNull);
      expect(Listing.listFrom([listingRow(), 'x', {...listingRow(), 'id': null}]).length, 1);
    });
  });

  group('stays', () {
    test('a quote that adds up is read; one that does not is dropped', () {
      final q = {
        'lines': stayLines(), 'subtotal_minor': 265000, 'tax_minor': 34450, 'total_minor': 299450, 'units': 3,
        'starts_at': '2026-12-18T20:00:00Z', 'ends_at': '2026-12-21T16:00:00Z', 'check_in': '2026-12-18',
        'check_out': '2026-12-21', 'cancel_terms': 'Free to cancel until it starts.',
      };
      expect(StayQuote.fromJson(q)!.total, 299450);
      expect(StayQuote.fromJson(q)!.checkIn, DateTime.utc(2026, 12, 18));
      expect(StayQuote.fromJson({...q, 'total_minor': 299451}), isNull);
      expect(StayQuote.fromJson({...q, 'tax_minor': 34451}), isNull);
      expect(StayQuote.fromJson({...q, 'ends_at': '2026-12-18T20:00:00Z'}), isNull);
    });

    test('a booking reads when, and what happened', () {
      final b = StayBooking.fromJson(bookingRow())!;
      expect(b.when, 'Fri, Dec 18 to Mon, Dec 21 · 3 nights');
      expect(b.guestsText, '2 guests');
      expect(b.statusText, 'Waiting for the host');
      expect(b.hostStatusText, 'New request · answer by Sun, Dec 6 · 3:00 PM ET');
      final y = StayBooking.fromJson(bookingRow(yacht: true))!;
      expect(y.when, 'Sat, Dec 12 · 2:00 PM to 6:00 PM ET · 4 hours');
      expect(StayBooking.fromJson(bookingRow(status: 'declined', declineReason: 'Closed that week.'))!.statusText,
          'Declined: Closed that week.');
      expect(StayBooking.fromJson(bookingRow(status: 'cancelled', cancelledBy: 'host', cancelReason: 'A leak.'))!
          .statusText, 'Cancelled by the host: A leak.');
      expect(StayBooking.fromJson(bookingRow(status: 'cancelled', cancelledBy: 'admin', cancelReason: 'Flooding.'))!
          .statusText, 'Cancelled by the desk: Flooding.');
      expect(StayBooking.fromJson(bookingRow(status: 'cancelled', cancelledBy: 'customer', charged: 149725))!
          .statusText, 'Cancelled · CA\$1,497.25 cancellation fee');
      expect(StayBooking.fromJson(bookingRow(status: 'cancelled', cancelledBy: 'customer', charged: 0))!.statusText,
          'Cancelled');
      expect(StayBooking.fromJson(bookingRow(status: 'cancelled', cancelledBy: 'customer'))!.hostStatusText,
          'Cancelled by the guest');
      expect(StayBooking.fromJson(bookingRow(status: 'expired'))!.statusText, 'No answer in time');
    });

    test('bookings that do not add up, or have an unknown state, are dropped', () {
      expect(StayBooking.fromJson(bookingRow(total: 1)), isNull);
      expect(StayBooking.fromJson(bookingRow(status: 'lost')), isNull);
      expect(StayBooking.fromJson({...bookingRow(), 'check_in': '2026-02-30'})!.checkIn, isNull,
          reason: 'a day that does not exist is not read');
    });

    test('the host desk sorts requests by where they stand', () {
      final d = HostDesk.fromJson({
        'approved': true, 'missing': <String>[], 'listings': [listingRow()],
        'bookings': [bookingRow(), {...bookingRow(status: 'accepted'), 'id': 'b2'}, {...bookingRow(status: 'expired'), 'id': 'b3'}],
      })!;
      expect([d.waiting.single.id, d.upcoming.single.id, d.past.single.id], ['b1', 'b2', 'b3']);
      expect(HostDesk.fromJson({'approved': 'yes'}), isNull);
    });

    test('what a guest sends for nights and for a charter', () {
      expect(stayChoiceJson(ListingKind.villa, checkIn: DateTime(2026, 12, 18), checkOut: DateTime(2026, 12, 21),
          guests: 2, note: '  '), {'check_in': '2026-12-18', 'check_out': '2026-12-21', 'guests': 2});
      expect(stayChoiceJson(ListingKind.yacht, startsAt: DateTime.utc(2026, 12, 12, 19), hours: 4, guests: 6,
          note: ' Birthday. '), {'starts_at': '2026-12-12T19:00:00.000Z', 'hours': 4, 'guests': 6, 'note': 'Birthday.'});
      expect(nightsBetween(DateTime(2027, 3, 13), DateTime(2027, 3, 15)), 2, reason: 'across the clock change');
      expect(stayNoteProblem('x' * 501), 'Keep the note to 500 characters.');
      expect(stayNoteProblem('x' * 500), isNull);
    });

    test('the cancellation terms in words', () {
      expect(cancelTermsText(7, 50), 'Free to cancel until 7 days before it starts; after that 50% of the total is kept.');
      expect(cancelTermsText(1, 100), 'Free to cancel until 1 day before it starts; after that 100% of the total is kept.');
      expect(cancelTermsText(0, 25), 'Free to cancel until it starts; 25% of the total is kept after that.');
      expect(cancelTermsText(14, 0), 'Free to cancel until it starts.');
    });
  });

  group('the listing form', () {
    ListingDraft ok() => ListingDraft(kind: ListingKind.villa, title: 'Lakeside villa', area: 'Muskoka',
        address: '12 Shore Road', price: '800', fee: '250');
    test('each problem in the database\'s words', () {
      expect(listingProblem(ok()), isNull);
      expect(listingProblem(ok()..kind = null), 'Choose what kind of place this is.');
      expect(listingProblem(ok()..title = 'ab'), 'Give the place a title (3 to 80 characters).');
      expect(listingProblem(ok()..description = 'x' * 1001), 'Keep the description to 1,000 characters.');
      expect(listingProblem(ok()..area = 'M'), 'Say where it is, as guests will see it (a town or a neighbourhood).');
      expect(listingProblem(ok()..address = '12'),
          'Enter the address (or the marina and berth) guests are given once you accept.');
      expect(listingProblem(ok()..maxGuests = 51), 'Guests: 1 to 50.');
      expect(listingProblem(ok()..bedrooms = -1), 'Bedrooms (or cabins): 0 to 30.');
      expect(listingProblem(ok()..price = '49.99'), 'Set a price per night between \$50 and \$100,000.');
      expect(listingProblem(ok()..price = '100000.01'), 'Set a price per night between \$50 and \$100,000.');
      expect(listingProblem(ok()..price = '100000'), isNull);
      expect(listingProblem(ok()..kind = ListingKind.yacht..price = 'x'), 'Set a price per hour between \$50 and \$100,000.');
      expect(listingProblem(ok()..fee = '10000.01'), 'Set the cleaning fee between \$0 and \$10,000.');
      expect(listingProblem(ok()..kind = ListingKind.yacht..fee = '-1'), 'Set the crew and fuel fee between \$0 and \$10,000.');
      expect(listingProblem(ok()..minUnits = 31), 'The shortest stay: 1 to 30 nights.');
      expect(listingProblem(ok()..kind = ListingKind.yacht..minUnits = 13), 'The shortest charter: 1 to 12 hours.');
      expect(listingProblem(ok()..kind = ListingKind.yacht..minUnits = 12), isNull);
      expect(listingProblem(ok()..noticeHours = 1), 'Set the notice you need: 2 hours to 30 days.');
      expect(listingProblem(ok()..freeCancelDays = 61), 'Free cancellation: 0 to 60 days before it starts.');
      expect(listingProblem(ok()..lateCancelPercent = 101), 'What is kept after that: 0 to 100 percent.');
    });

    test('what is sent, and an existing listing opened again', () {
      final j = ok().toJson();
      expect(j['price_minor'], 80000);
      expect(j['fee_minor'], 25000);
      expect(j.containsKey('id'), isFalse);
      final again = ListingDraft.of(Listing.fromJson({...listingRow(), 'address': '12 Shore Road'})!);
      expect(again.toJson()['id'], 'l1');
      expect(again.price, '800.00');
      expect(again.address, '12 Shore Road');
      for (final v in [...listingNotices]) {
        expect(v >= 2 && v <= 720, isTrue);
      }
      for (final v in listingFreeCancelDays) {
        expect(v >= 0 && v <= 60, isTrue);
      }
      for (final v in listingLatePercents) {
        expect(v >= 0 && v <= 100, isTrue);
      }
    });
  });

  group('hotels and flights', () {
    final today = DateTime(2026, 12, 5);
    TravelDraft flight() => TravelDraft(destination: 'London Heathrow', origin: 'Toronto Pearson',
        departOn: DateTime(2027, 1, 4));
    TravelDraft hotel() => TravelDraft(kind: TravelKind.hotel, destination: 'Paris', departOn: DateTime(2027, 1, 4),
        returnOn: DateTime(2027, 1, 8));

    test('each problem in the database\'s words', () {
      expect(travelProblem(flight(), today: today), isNull);
      expect(travelProblem(hotel(), today: today), isNull);
      expect(travelProblem(flight()..destination = 'L', today: today), 'Say where you are going (2 to 120 characters).');
      expect(travelProblem(flight()..origin = '', today: today), 'Say where you fly from (2 to 120 characters).');
      expect(travelProblem(hotel()..origin = '', today: today), isNull, reason: 'a hotel has no departure');
      expect(travelProblem(flight()..departOn = today, today: today), 'Choose a date from tomorrow, up to a year ahead.');
      expect(travelProblem(flight()..departOn = DateTime(2027, 12, 6), today: today),
          'Choose a date from tomorrow, up to a year ahead.');
      expect(travelProblem(flight()..departOn = DateTime(2027, 12, 5), today: today), isNull);
      expect(travelProblem(hotel()..returnOn = DateTime(2027, 1, 4), today: today),
          'Choose the day you leave: after the day you arrive, within 60 nights.');
      expect(travelProblem(hotel()..returnOn = DateTime(2027, 3, 6), today: today),
          'Choose the day you leave: after the day you arrive, within 60 nights.');
      expect(travelProblem(flight()..returnOn = DateTime(2027, 1, 3), today: today),
          'The return is on or after the day you leave, or leave it empty for one way.');
      expect(travelProblem(flight()..returnOn = DateTime(2027, 1, 4), today: today), isNull);
      expect(travelProblem(flight()..travellers = 21, today: today), 'Travellers: 1 to 20.');
      expect(travelProblem(hotel()..rooms = 11, today: today), 'Rooms: 1 to 10.');
      expect(travelProblem(flight()..budget = '1000000.01', today: today), 'Set a budget up to \$1,000,000, or leave it empty.');
      expect(travelProblem(flight()..budget = 'lots', today: today), 'Set a budget up to \$1,000,000, or leave it empty.');
      expect(travelProblem(flight()..notes = 'x' * 1001, today: today), 'Keep the notes to 1,000 characters.');
    });

    test('only the fields for the kind are sent', () {
      expect(flight().toJson(), {'kind': 'flight', 'destination': 'London Heathrow', 'origin': 'Toronto Pearson',
          'depart_on': '2027-01-04', 'travellers': 2, 'cabin': 'business'});
      expect((hotel()..budget = '5,000'..notes = ' Quiet room. ').toJson(), {'kind': 'hotel', 'destination': 'Paris',
          'depart_on': '2027-01-04', 'return_on': '2027-01-08', 'travellers': 2, 'rooms': 1, 'budget_minor': 500000,
          'notes': 'Quiet room.'});
    });

    test('a request and its quotes are read; a quote that does not add up is dropped', () {
      final r = TravelRequest.fromJson({
        'id': 't1', 'kind': 'flight', 'destination': 'London Heathrow', 'origin': 'Toronto Pearson',
        'depart_on': '2027-01-04', 'return_on': null, 'travellers': 2, 'cabin': 'business', 'status': 'quoted',
        'quotes': [
          {'id': 'q1', 'supplier': 'Example Air', 'lines': [{'label': 'Seats', 'amount_minor': 840000},
            {'label': 'Service', 'amount_minor': 25000}], 'total_minor': 865000, 'terms': 'No refunds.',
            'valid_until': '2026-12-08T21:00:00Z', 'status': 'open'},
          {'id': 'q2', 'supplier': 'Example Air', 'lines': [{'label': 'Seats', 'amount_minor': 1}], 'total_minor': 2,
            'terms': 'x', 'valid_until': '2026-12-08T21:00:00Z', 'status': 'open'},
        ],
      })!;
      expect(r.title, 'Toronto Pearson to London Heathrow');
      expect(r.dates, 'Mon, Jan 4 · one way');
      expect(r.party, '2 travellers · Business');
      expect(r.quotes.single.canAccept, isTrue);
      expect(r.canCancel, isTrue);
      final h = TravelRequest.fromJson({'id': 't2', 'kind': 'hotel', 'destination': 'Paris', 'depart_on': '2027-01-04',
        'return_on': '2027-01-08', 'travellers': 2, 'rooms': 1, 'status': 'booked', 'booking_reference': 'PAR-1'})!;
      expect(h.title, 'Hotel in Paris');
      expect(h.dates, 'Mon, Jan 4 to Fri, Jan 8 · 4 nights');
      expect(h.party, '2 travellers · 1 room');
      expect(h.statusText, 'Booked · reference PAR-1');
      expect(h.canCancel, isFalse);
      expect(TravelRequest.fromJson({'id': 't3', 'kind': 'train', 'destination': 'x', 'depart_on': '2027-01-04',
        'travellers': 1, 'status': 'requested'}), isNull);
    });

    test('the desk\'s quote form', () {
      final lines = [QuoteLineDraft('Seats', 840000)];
      expect(travelQuoteProblem(supplier: 'Example Air', lines: lines, validDays: 3, terms: 'No refunds.'), isNull);
      expect(travelQuoteProblem(supplier: 'x', lines: lines, validDays: 3, terms: 'No refunds.'),
          'Name the supplier (the hotel or the airline).');
      expect(travelQuoteProblem(supplier: 'Example Air', lines: [], validDays: 3, terms: 'No refunds.'), 'Add 1 to 12 lines.');
      expect(travelQuoteProblem(supplier: 'Example Air', lines: [QuoteLineDraft('Seats')], validDays: 3, terms: 'x y'),
          'Each line needs a description and an amount.');
      expect(travelQuoteProblem(supplier: 'Example Air', lines: [QuoteLineDraft('Seats', 0)], validDays: 3, terms: 'x y'),
          'The quote must be more than \$0.');
      expect(travelQuoteProblem(supplier: 'Example Air', lines: lines, validDays: 15, terms: 'No refunds.'),
          'A quote is valid for 1 to 14 days.');
      expect(travelQuoteProblem(supplier: 'Example Air', lines: lines, validDays: 3, terms: ' '),
          'Write the supplier\'s terms: what can be changed or refunded.');
      expect(travelQuoteJson(supplier: ' Example Air ', lines: lines, validDays: 3, terms: 'No refunds.'), {
        'supplier': 'Example Air', 'lines': [{'label': 'Seats', 'amount_minor': 840000}], 'valid_days': 3,
        'terms': 'No refunds.'});
    });
  });

  group('agrees with the database', () {
    final sql = File('../../supabase/migrations/20261210100000_travel.sql').readAsStringSync();
    test('kinds, states and limits', () {
      for (final k in ListingKind.values) {
        expect(sql, contains("('${k.db}', '${k.label}', '${k.unit}', '${k.feeLabel}'"), reason: k.db);
      }
      expect(sql, contains("check (status in (${StayStatus.values.map((s) => "'${s.db}'").join(', ')}))"));
      expect(sql, contains("check (status in (${TravelStatus.values.map((s) => "'${s.db}'").join(', ')}))"));
      expect(sql, contains("check (kind in (${TravelKind.values.map((s) => "'${s.db}'").join(', ')}))"));
      expect(sql, contains("check (cabin in (${Cabin.values.map((s) => "'${s.db}'").join(', ')}))"));
      for (final limit in ['price_minor between 5000 and 10000000', 'fee_minor between 0 and 1000000',
          'notice_hours between 2 and 720', 'free_cancel_days between 0 and 60', 'late_cancel_percent between 0 and 100',
          'max_guests between 1 and 50', 'bedrooms between 0 and 30', 'travellers between 1 and 20',
          'rooms between 1 and 10']) {
        expect(sql, contains(limit), reason: limit);
      }
    });

    test('the same sentences', () {
      for (final s in [
        'Choose what kind of place this is.', 'Give the place a title (3 to 80 characters).',
        'Keep the description to 1,000 characters.', 'Say where it is, as guests will see it (a town or a neighbourhood).',
        'Enter the address (or the marina and berth) guests are given once you accept.', 'Guests: 1 to 50.',
        'Bedrooms (or cabins): 0 to 30.', r'between $50 and $100,000.', r'fee between $0 and $10,000.',
        'The shortest charter: 1 to 12 hours.', 'The shortest stay: 1 to 30 nights.',
        'Set the notice you need: 2 hours to 30 days.', 'Free cancellation: 0 to 60 days before it starts.',
        'What is kept after that: 0 to 100 percent.', 'Keep the note to 500 characters.',
        'Say where you are going (2 to 120 characters).', 'Say where you fly from (2 to 120 characters).',
        'Choose a date from tomorrow, up to a year ahead.',
        'Choose the day you leave: after the day you arrive, within 60 nights.',
        'The return is on or after the day you leave, or leave it empty for one way.', 'Travellers: 1 to 20.',
        'Rooms: 1 to 10.', r'Set a budget up to $1,000,000, or leave it empty.', 'Keep the notes to 1,000 characters.',
        'Name the supplier (the hotel or the airline).', 'A quote is valid for 1 to 14 days.',
        "Write the supplier''s terms: what can be changed or refunded.", 'Free to cancel until it starts.',
        "'Free to cancel until it starts; %s%% of the total is kept after that.'",
        "'Free to cancel until %s %s before it starts; after that %s%% of the total is kept.'",
      ]) {
        expect(sql, contains(s), reason: s);
      }
    });

    test('the forms send only whitelisted fields; the fields read are returned', () {
      final listingWhite = RegExp(r"if k not in \('id', 'kind', 'title'[^)]*\)").firstMatch(sql)!.group(0)!;
      for (final k in ListingDraft(id: 'x', kind: ListingKind.villa, price: '800').toJson().keys) {
        expect(listingWhite, contains("'$k'"), reason: k);
      }
      final travelWhite = RegExp(r"if k not in \('kind', 'destination'[^)]*\)").firstMatch(sql)!.group(0)!;
      for (final d in [
        TravelDraft(departOn: DateTime(2027), returnOn: DateTime(2027), budget: '1', notes: 'x'),
        TravelDraft(kind: TravelKind.hotel, departOn: DateTime(2027), returnOn: DateTime(2027)),
      ]) {
        for (final k in d.toJson().keys) {
          expect(travelWhite, contains("'$k'"), reason: k);
        }
      }
      final stayWhite = RegExp(r"if k not in \('check_in', 'check_out'[^)]*\)").firstMatch(sql)!.group(0)!;
      for (final k in ['check_in', 'check_out', 'starts_at', 'hours', 'guests', 'note']) {
        expect(stayWhite, contains("'$k'"), reason: k);
      }
      final quoteWhite = RegExp(r"if k not in \('supplier'[^)]*\)").firstMatch(sql)!.group(0)!;
      for (final k in travelQuoteJson(supplier: 'x', lines: [], validDays: 1, terms: 'x').keys) {
        expect(quoteWhite, contains("'$k'"), reason: k);
      }
      for (final k in [
        'approved', 'missing', 'listings', 'bookings', 'blocks', 'first_day', 'last_day', 'taken_days', 'taken_times',
        'kind_label', 'unit', 'fee_label', 'area', 'address', 'max_guests', 'bedrooms', 'min_units', 'notice_hours',
        'free_cancel_days', 'late_cancel_percent', 'cancel_terms', 'host_name', 'host_email', 'open_bookings',
        'hidden_by_desk', 'hidden_note', 'check_in', 'check_out', 'starts_at', 'ends_at', 'units', 'guests', 'lines',
        'subtotal_minor', 'tax_minor', 'total_minor', 'respond_by', 'decline_reason', 'cancelled_by', 'cancel_reason',
        'cancellation_charged_minor', 'can_cancel', 'cancel_fee_minor', 'cancel_message', 'guest_first_name',
        'guest_name', 'guest_email', 'listing_id', 'destination', 'origin', 'depart_on', 'return_on', 'travellers',
        'rooms', 'cabin', 'budget_minor', 'notes', 'quotes', 'supplier', 'terms', 'valid_until', 'booking_reference',
        'closed_note', 'customer_name', 'customer_email',
      ]) {
        expect(sql, contains("'$k'"), reason: k);
      }
    });
  });
}
