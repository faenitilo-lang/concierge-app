import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

const yorkville = Place('Yorkville Avenue', '100 Yorkville Ave', 43.67, -79.39);
const union = Place('Union Station', '65 Front St W', 43.64, -79.38);

Map<String, Object?> row([Map<String, Object?> more = const {}]) => {
      'id': 'r1', 'side': 'customer', 'status': 'accepted', 'category': 'black_suv', 'kind': 'trip', 'mode': 'reserve',
      'pickup': yorkville.toJson(), 'dropoff': union.toJson(), 'pickup_at': '2026-12-06T20:00:00Z', 'total_minor': 9000,
      'lines': [], ...more,
    };

void main() {
  test('a booking carries the note trimmed, and none when blank', () {
    final d = BookingDraft(pickup: yorkville, dropoff: union, note: '  Flight AC 101  ');
    expect(draftToJson(d)['note'], 'Flight AC 101');
    expect(draftToJson(d..note = '   ').containsKey('note'), isFalse);
    expect(BookingDraft().note, '');
  });

  test('a note too long stops the booking with the database\'s words', () {
    final d = BookingDraft(pickup: yorkville, dropoff: union, note: 'x' * 301);
    expect(bookingProblems(d), contains('The note can be up to 300 characters.'));
    expect(bookingProblems(d..note = ' ${'x' * 300} '), isNot(contains('The note can be up to 300 characters.')));
    expect(rideNoteProblem('x' * 300), isNull);
    expect(rideNoteProblem('x' * 301), 'The note can be up to 300 characters.');
    expect(rideNoteMax, 300);
  });

  test('a ride reads its note; another note keeps everything else', () {
    final d = RideDetail.fromJson(row({'chauffeur_note': 'Sign: LANE', 'rate_until': '2026-12-13T20:00:00Z',
        'lost_until': '2027-01-05T20:00:00Z', 'credit_used_minor': 500}))!;
    expect(d.summary.note, 'Sign: LANE');
    expect(RideDetail.fromJson(row())!.summary.note, isNull);
    expect(RideDetail.fromJson(row({'chauffeur_note': ''}))!.summary.note, isNull);
    final e = d.withNote('Child seat');
    expect((e.summary.note, e.summary.id, e.summary.title, e.rateUntil, e.lostUntil, e.creditUsed, e.side),
        ('Child seat', 'r1', 'Yorkville Avenue → Union Station', d.rateUntil, d.lostUntil, 500, 'customer'));
    expect(d.withNote(null).summary.note, isNull);
    expect(RideSummary.fromRow(row({'chauffeur_note': 'x'}))!.withNote(null).total, 9000);
  });

  test('the note can be changed until the ride starts', () {
    expect([for (final s in RideStatus.values) if (noteChangeable(s)) s.db],
        [for (final s in RideStatus.values) if (!['in_progress', 'completed', 'cancelled', 'no_driver'].contains(s.db)) s.db]);
    expect(noteChangeable(RideStatus.arrived), isTrue);
    expect(noteChangeable(RideStatus.inProgress), isFalse);
  });
}
