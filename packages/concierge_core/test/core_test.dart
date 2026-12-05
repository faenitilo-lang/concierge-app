import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

void main() {
  group('money', () {
    test('formats cents as CAD without floating point', () {
      expect(formatCad(123450), 'CA\$1,234.50');
      expect(formatCad(9500, dropZeroCents: true), 'CA\$95');
      expect(formatCad(-2500), '-CA\$25.00');
      expect(formatCad(null), 'Request a quote');
      expect(formatCad(100000000), 'CA\$1,000,000.00');
    });
    test('parses typed amounts', () {
      expect(parseMinor('1,234.5'), 123450);
      expect(parseMinor('CA\$80'), 8000);
      expect(parseMinor('0.07'), 7);
      expect(parseMinor('-5'), isNull);
      expect(parseMinor('1.234'), isNull);
      expect(parseMinor('abc'), isNull);
    });
    test('13% tax rounds half up to the cent', () {
      expect(taxOn(10000, 1300), 1300);
      expect(taxOn(1050, 1300), 137); // 136.5 -> 137
      expect(taxOn(0, 1300), 0);
    });
  });

  group('categories and statuses', () {
    test('read the database ids, and refuse unknown ones', () {
      expect(Category.fromDb('black_suv'), Category.blackSuv);
      expect(Category.blackSuv.label, 'Black SUV');
      expect(Category.fromDb('hovercraft'), isNull);
      expect(RideStatus.fromDb('en_route'), RideStatus.enRoute);
      expect(RideStatus.fromDb('teleported'), isNull);
    });
    test('the chauffeur moves a ride on one step at a time', () {
      var s = RideStatus.accepted;
      final seen = <RideStatus>[s];
      while (s.chauffeurNext != null) {
        s = s.chauffeurNext!.to;
        seen.add(s);
      }
      expect(seen, [RideStatus.accepted, RideStatus.enRoute, RideStatus.arrived, RideStatus.inProgress, RideStatus.completed]);
      expect(RideStatus.searching.chauffeurNext, isNull);
    });
    test('the customer cannot cancel a journey that has started or ended', () {
      expect(RideStatus.accepted.customerCanCancel, isTrue);
      expect(RideStatus.inProgress.customerCanCancel, isFalse);
      expect(RideStatus.completed.customerCanCancel, isFalse);
    });
  });

  group('quotes from the database', () {
    Map<String, Object?> reply({int total = 11300}) => {
          'lines': [
            {'label': 'Black SUV fare · 12 km, about 24 min', 'amount_minor': 10000, 'kind': 'service'},
            {'label': 'HST 13%', 'amount_minor': 1300, 'kind': 'tax'},
          ],
          'subtotal_minor': 10000,
          'tax_minor': 1300,
          'total_minor': total,
          'km': 12.0,
          'minutes': 24,
          'cancel_fee_minor': 2500,
          'free_cancel_minutes': 60,
          'pickup_at': '2026-12-05T19:00:00Z',
          'errors': <String>[],
        };
    test('are read when they add up', () {
      final q = Quote.fromJson(reply())!;
      expect(q.total, 11300);
      expect(q.bookable, isTrue);
      expect(q.pickupAt, DateTime.utc(2026, 12, 5, 19));
    });
    test('are refused when they do not add up or are malformed', () {
      expect(Quote.fromJson(reply(total: 11299)), isNull);
      expect(Quote.fromJson({'lines': 'x'}), isNull);
      expect(Quote.fromJson(null), isNull);
    });
  });

  group('Toronto time', () {
    test('formats an instant in Toronto', () {
      expect(TorontoTime.format(DateTime.utc(2026, 12, 6, 0, 0)), 'Sat, Dec 5 · 7:00 PM ET');
      expect(TorontoTime.format(DateTime.utc(2026, 7, 1, 23, 30)), 'Wed, Jul 1 · 7:30 PM ET');
    });
    test('a time skipped when the clocks go forward does not exist', () {
      expect(TorontoTime.toInstant(DateTime(2027, 3, 14), 2, 30), isNull);
      expect(TorontoTime.toInstant(DateTime(2027, 3, 14), 3, 30), DateTime.utc(2027, 3, 14, 7, 30));
      expect(TorontoTime.toInstant(DateTime(2026, 12, 5), 19, 0), DateTime.utc(2026, 12, 6, 0, 0));
    });
  });

  group('booking checks', () {
    const a = Place('Yorkville Avenue', '100 Yorkville Ave, Toronto', 43.6708, -79.3935);
    const b = Place('Toronto Pearson, Terminal 3', '6301 Silver Dart Dr, Mississauga', 43.6813, -79.6127);
    final now = DateTime.utc(2026, 12, 5, 12);
    test('a complete ride now has no problems', () {
      expect(bookingProblems(BookingDraft(pickup: a, dropoff: b), now: now), isEmpty);
    });
    test('names what is missing or wrong', () {
      expect(bookingProblems(BookingDraft(), now: now), ['Choose a pickup.', 'Choose a destination.']);
      expect(bookingProblems(BookingDraft(pickup: a, dropoff: a), now: now), ['Pickup and destination are the same place.']);
      expect(bookingProblems(BookingDraft(pickup: a, dropoff: b, category: Category.executive, passengers: 4), now: now),
          ['Executive seats up to 3. Choose Group for more passengers.']);
      expect(bookingProblems(BookingDraft(pickup: a, kind: BookingKind.hourly, category: Category.prestige, hours: 2), now: now),
          ['Prestige by the hour has a 3-hour minimum.']);
    });
    test('a reservation needs a time at least an hour ahead', () {
      expect(bookingProblems(BookingDraft(pickup: a, dropoff: b, mode: BookingMode.reserve), now: now), ['Choose a date and time.']);
      expect(bookingProblems(BookingDraft(pickup: a, dropoff: b, mode: BookingMode.reserve, pickupAt: now.add(const Duration(minutes: 30))), now: now),
          ['Reservations need at least 60 minutes. Choose Ride now for sooner.']);
      expect(bookingProblems(BookingDraft(pickup: a, dropoff: b, mode: BookingMode.reserve, pickupAt: now.add(const Duration(hours: 3))), now: now), isEmpty);
    });
  });
}
