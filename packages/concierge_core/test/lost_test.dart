import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

Map<String, Object?> row([Map<String, Object?> more = const {}]) => {
      'id': 'l1',
      'ride_id': 'r1',
      'description': 'A black umbrella',
      'status': 'reported',
      'reported_at': '2026-12-05T20:00:00Z',
      'pickup_at': '2026-12-05T18:00:00Z',
      'pickup': 'Yorkville Avenue',
      ...more,
    };

void main() {
  group('a report before it is sent', () {
    test('says what you left', () {
      expect(lostReportProblem('  ab '), 'Say what you left, and where if you know.');
      expect(lostReportProblem('abc'), isNull);
      expect(lostReportProblem('x' * 300), isNull);
      expect(lostReportProblem('x' * 301), 'The description can be up to 300 characters.');
      expect(lostReportProblem(' ${'x' * 300} '), isNull);
    });

    test("the chauffeur's answer", () {
      expect(lostAnswerProblem(null, ''), 'Say whether you found it.');
      expect(lostAnswerProblem(true, '  '), 'Say where it is now, so the desk can arrange the return.');
      expect(lostAnswerProblem(true, 'In my glovebox'), isNull);
      expect(lostAnswerProblem(false, ''), isNull);
      expect(lostAnswerProblem(false, 'x' * 301), 'The note can be up to 300 characters.');
      expect(lostAnswerProblem(false, 'x' * 300), isNull);
    });

    test('the desk closing it', () {
      final reported = LostItem.fromJson(row())!, found = LostItem.fromJson(row({'status': 'found'}))!;
      expect(lostCloseProblem(reported, true, 'Returned to the hotel.'),
          'Only something the chauffeur found can be marked returned.');
      expect(lostCloseProblem(found, true, 'Returned to the hotel.'), isNull);
      expect(lostCloseProblem(reported, false, ' ok '), 'Say what happened, for the customer.');
      expect(lostCloseProblem(reported, false, 'Not there.'), isNull);
      expect(lostCloseProblem(reported, false, 'x' * 301), 'The note can be up to 300 characters.');
      expect(lostCloseProblem(reported, false, 'x' * 300), isNull);
    });
  });

  group('reading a report', () {
    test('every field', () {
      final x = LostItem.fromJson(row({
        'status': 'found', 'dropoff': 'Union Station', 'chauffeur_note': 'Glovebox', 'desk_note': 'Sent',
        'answered_at': '2026-12-05T21:00:00Z', 'closed_at': '2026-12-06T09:00:00Z', 'chauffeur_name': 'Sam',
        'customer_first_name': 'Avery', 'customer_name': 'Avery Lane', 'customer_email': 'avery@example.test',
        'customer_phone': '+14165550100', 'chauffeur_phone': '+14165550111',
      }))!;
      expect([x.id, x.rideId, x.description, x.pickup, x.dropoff, x.title],
          ['l1', 'r1', 'A black umbrella', 'Yorkville Avenue', 'Union Station', 'Yorkville Avenue → Union Station']);
      expect(x.status, LostStatus.found);
      expect([x.reportedAt, x.pickupAt, x.answeredAt, x.closedAt], [DateTime.utc(2026, 12, 5, 20),
        DateTime.utc(2026, 12, 5, 18), DateTime.utc(2026, 12, 5, 21), DateTime.utc(2026, 12, 6, 9)]);
      expect([x.chauffeurNote, x.deskNote, x.chauffeurName, x.customerFirstName, x.customerName, x.customerEmail,
        x.customerPhone, x.chauffeurPhone], ['Glovebox', 'Sent', 'Sam', 'Avery', 'Avery Lane',
        'avery@example.test', '+14165550100', '+14165550111']);
      expect(x.open, isFalse);
      final y = LostItem.fromJson(row())!;
      expect(y.open, isTrue);
      expect(y.title, 'Yorkville Avenue');
    });

    test('a row it cannot trust is left out', () {
      for (final k in ['id', 'ride_id', 'description', 'status', 'reported_at', 'pickup_at', 'pickup']) {
        expect(LostItem.fromJson({...row()}..remove(k)), isNull, reason: k);
      }
      expect(LostItem.fromJson(row({'status': 'lost'})), isNull);
      expect(LostItem.fromJson('x'), isNull);
      expect(LostItem.listFrom([row(), row({'status': 'x'}), 'x', row({'id': 'l2'})]).map((x) => x.id), ['l1', 'l2']);
      expect(LostItem.listFrom(null), isEmpty);
    });

    test('every state', () {
      expect([for (final s in LostStatus.values) LostStatus.fromDb(s.db)], LostStatus.values);
      expect([for (final s in LostStatus.values) s.db], ['reported', 'found', 'not_found', 'returned', 'closed']);
      expect([for (final s in LostStatus.values) s.label],
          ['Asked the chauffeur', 'Found', 'Not found', 'Returned', 'Closed']);
    });

    test('what the customer reads', () {
      String say(Map<String, Object?> m) => LostItem.fromJson(row(m))!.customerSentence;
      expect(say({}), 'We asked your chauffeur to look. Their answer shows here.');
      expect(say({'chauffeur_name': 'Sam'}), 'We asked Sam to look. Their answer shows here.');
      expect(say({'status': 'found'}), 'Found. The desk will arrange the return with you.');
      expect(say({'status': 'found', 'chauffeur_note': 'In the glovebox'}),
          'Found: In the glovebox. The desk will arrange the return with you.');
      expect(say({'status': 'not_found'}), 'Not found in the car. The desk will follow up.');
      expect(say({'status': 'returned'}), 'Returned.');
      expect(say({'status': 'returned', 'desk_note': 'Left at your hotel.'}), 'Returned: Left at your hotel.');
      expect(say({'status': 'closed'}), 'Closed.');
      expect(say({'status': 'closed', 'desk_note': 'Not in the car.'}), 'Closed: Not in the car.');
    });

    test('copyWith keeps what it is not given', () {
      final x = LostItem.fromJson(row({'chauffeur_note': 'Glovebox', 'customer_name': 'Avery Lane'}))!;
      final y = x.copyWith(status: LostStatus.returned, deskNote: 'Sent', closedAt: DateTime.utc(2026, 12, 6));
      expect([y.status, y.chauffeurNote, y.deskNote, y.closedAt, y.customerName, y.description],
          [LostStatus.returned, 'Glovebox', 'Sent', DateTime.utc(2026, 12, 6), 'Avery Lane', 'A black umbrella']);
      expect(x.copyWith(status: LostStatus.notFound, clearChauffeurNote: true).chauffeurNote, isNull);
    });
  });

  test("a ride's page says until when something can be reported", () {
    final d = RideDetail.fromJson({
      'id': 'r1', 'side': 'customer', 'status': 'completed', 'category': 'black_suv', 'kind': 'trip', 'mode': 'reserve',
      'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave', 'lat': 43.67, 'lng': -79.39},
      'dropoff': {'label': 'Union Station', 'address': '65 Front St W', 'lat': 43.64, 'lng': -79.38},
      'pickup_at': '2026-12-05T18:00:00Z', 'total_minor': 9000, 'lines': [], 'lost_until': '2027-01-04T18:00:00Z',
    });
    expect(d!.lostUntil, DateTime.utc(2027, 1, 4, 18));
    expect(d.rated(RideRating(stars: 5, ratedAt: DateTime.utc(2026, 12, 5))).lostUntil, DateTime.utc(2027, 1, 4, 18));
  });
}
