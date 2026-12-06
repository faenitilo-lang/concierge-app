import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

void main() {
  test('a rating is checked the way the database checks it', () {
    expect(ratingProblem(null, ''), 'Choose 1 to 5 stars.');
    expect(ratingProblem(0, ''), 'Choose 1 to 5 stars.');
    expect(ratingProblem(6, ''), 'Choose 1 to 5 stars.');
    expect(ratingProblem(1, ''), isNull);
    expect(ratingProblem(5, '  ${'x' * 500}  '), isNull, reason: 'spaces around are tidied away');
    expect(ratingProblem(5, 'x' * 501), 'The comment can be up to 500 characters.');
    expect([for (var s = 1; s <= 5; s++) starsLabel(s)],
        ['Poor', 'Below what we promise', 'Fine', 'Very good', 'Excellent']);
    expect(starsLabel(0), '');
  });

  test('a ride\'s page reads the rating and until when it may be given', () {
    final base = {
      'id': 'r1', 'side': 'customer', 'status': 'completed', 'category': 'black_suv', 'kind': 'trip', 'mode': 'reserve',
      'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave', 'lat': 43.67, 'lng': -79.39},
      'dropoff': {'label': 'Union Station', 'address': '65 Front St W', 'lat': 43.64, 'lng': -79.38},
      'pickup_at': '2026-12-04T20:00:00Z', 'total_minor': 9000, 'lines': [],
    };
    final none = RideDetail.fromJson({...base, 'rating': null, 'rate_until': '2026-12-11T21:00:00Z'})!;
    expect(none.rating, isNull);
    expect(none.rateUntil, DateTime.utc(2026, 12, 11, 21));
    final r = RideDetail.fromJson({...base, 'rating': {'stars': 4, 'comment': 'Lovely.', 'rated_at': '2026-12-05T10:00:00Z',
        'followed_up_at': null, 'follow_up_note': null}})!;
    expect((r.rating!.stars, r.rating!.comment, r.rating!.ratedAt), (4, 'Lovely.', DateTime.utc(2026, 12, 5, 10)));
    expect(r.rateUntil, isNull);
    for (final bad in [{'stars': 0, 'rated_at': '2026-12-05T10:00:00Z'}, {'stars': 6, 'rated_at': '2026-12-05T10:00:00Z'},
        {'stars': 3}, 'x']) {
      expect(RideDetail.fromJson({...base, 'rating': bad})!.rating, isNull, reason: '$bad');
    }
    final desk = RideDetail.fromJson({...base, 'side': 'admin', 'rating': {'stars': 2, 'rated_at': '2026-12-05T10:00:00Z',
        'followed_up_at': '2026-12-05T12:00:00Z', 'follow_up_note': 'Called.'}})!;
    expect((desk.rating!.followedUpAt, desk.rating!.followUpNote, desk.rating!.comment),
        (DateTime.utc(2026, 12, 5, 12), 'Called.', null));
  });

  test('a chauffeur\'s standing: the average only once there are enough', () {
    final few = RatingSummary.fromJson({'count': 2, 'floor': 5, 'average': null, 'stars': null, 'last_90_days': null})!;
    expect(few.shown, isFalse);
    expect(few.sentence, '2 of 5 ratings so far. Your average shows once there are 5, so no customer can be recognised.');
    expect(RatingSummary.fromJson({'count': 0, 'floor': 5})!.sentence,
        'No ratings yet. Customers can rate a ride for 7 days after it ends.');
    final many = RatingSummary.fromJson({'count': 12, 'floor': 5, 'average': 4.6, 'stars': [0, 0, 1, 3, 8], 'last_90_days': 9})!;
    expect(many.shown, isTrue);
    expect(many.stars, [0, 0, 1, 3, 8]);
    expect(many.sentence, '4.6 out of 5 from 12 ratings (9 in the last 90 days).');
    expect(RatingSummary.fromJson({'count': 5, 'floor': 5, 'average': 5, 'stars': [0, 0, 0, 0, 5]})!.sentence,
        '5.0 out of 5 from 5 ratings.');
    expect(RatingSummary.fromJson({'count': 7, 'floor': 5, 'average': 4.1, 'stars': [1, 2]})!.stars, isNull);
    expect(RatingSummary.fromJson({'count': 7, 'floor': 5, 'stars': [1, 2, 'x', 4, 5]})!.stars, isNull);
    expect(RatingSummary.fromJson({'floor': 5}), isNull);
    expect(RatingSummary.fromJson({'count': 1}), isNull);
    expect(RatingSummary.fromJson('x'), isNull);
  });

  test('the desk\'s list drops rows it cannot trust', () {
    Map<String, Object?> row([Map<String, Object?> extra = const {}]) => {
          'ride_id': 'r1', 'stars': 2, 'comment': 'Late.', 'rated_at': '2026-12-05T10:00:00Z',
          'pickup_at': '2026-12-04T20:00:00Z', 'category': 'black_suv', 'pickup': 'Yorkville Avenue',
          'dropoff': 'Union Station', 'customer_name': 'Avery Lane', 'chauffeur_name': 'Sam',
          'followed_up_at': null, 'follow_up_note': null, ...extra,
        };
    final d = DeskRatings.fromJson({
      'ratings': [row(), row({'ride_id': 'r2', 'stars': 5, 'dropoff': null, 'category': 'nope'}), row({'stars': 9}),
        row({'pickup': null}), row({'rated_at': null}), row({'pickup_at': null}), row({'ride_id': null}), 7],
      'chauffeurs': [{'name': 'Sam', 'count': 5, 'average': 4.2, 'low': 1}, {'name': 'Kai', 'count': 1}, null],
    });
    expect([for (final r in d.ratings) r.rideId], ['r1', 'r2']);
    final a = d.ratings[0], b = d.ratings[1];
    expect((a.title, a.category, a.customerName, a.chauffeurName, a.comment), ('Yorkville Avenue → Union Station',
        Category.blackSuv, 'Avery Lane', 'Sam', 'Late.'));
    expect((a.low, a.waiting), (true, true));
    expect((b.title, b.category, b.low, b.waiting), ('Yorkville Avenue', null, false, false));
    final done = DeskRating.fromJson(row({'followed_up_at': '2026-12-05T12:00:00Z', 'follow_up_note': 'Called.'}))!;
    expect((done.low, done.waiting, done.followUpNote), (true, false, 'Called.'));
    expect(DeskRating.fromJson(row({'stars': 3}))!.low, isTrue);
    expect(DeskRating.fromJson(row({'stars': 4}))!.low, isFalse);
    expect([for (final c in d.chauffeurs) (c.name, c.count, c.average, c.low)], [('Sam', 5, 4.2, 1)]);
    expect(DeskRatings.fromJson(null).ratings, isEmpty);
  });
}
