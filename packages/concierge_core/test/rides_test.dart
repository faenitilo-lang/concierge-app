import 'dart:io';

import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

/// Rows shaped exactly like the database's (`rides` columns and `ride_detail`).
Map<String, Object?> row({String status = 'accepted', String kind = 'trip'}) => {
      'id': 'r1',
      'status': status,
      'category': 'black_suv',
      'kind': kind,
      'mode': 'now',
      'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave, Toronto', 'lat': 43.6708, 'lng': -79.3935},
      'dropoff': kind == 'trip'
          ? {'label': 'Pearson T3', 'address': '6301 Silver Dart Dr', 'lat': 43.6813, 'lng': -79.6127}
          : null,
      'hours': kind == 'hourly' ? 3 : null,
      'pickup_at': '2026-12-06T00:00:00+00:00',
      'total_minor': 11300,
      'final_total_minor': null,
      'cancellation_charged_minor': null,
    };

void main() {
  test('a ride row is read, and one it cannot trust is dropped', () {
    final r = RideSummary.fromRow(row())!;
    expect(r.status, RideStatus.accepted);
    expect(r.title, 'Yorkville Avenue → Pearson T3');
    expect(r.amountDue, 11300);
    expect(RideSummary.fromRow(row(status: 'teleported')), isNull);
    expect(RideSummary.fromRow({...row(), 'category': 'hovercraft'}), isNull);
    expect(RideSummary.fromRow({...row(), 'dropoff': null}), isNull, reason: 'a trip without a destination');
    expect(RideSummary.fromRow(row(kind: 'hourly'))!.title, 'Black SUV · 3 h from Yorkville Avenue');
    expect(RideSummary.listFrom([row(), {'id': 'bad'}, 'x']).length, 1);
  });

  test('what a cancelled or completed ride cost', () {
    expect(RideSummary.fromRow({...row(status: 'cancelled'), 'cancellation_charged_minor': 2500})!.amountDue, 2500);
    expect(RideSummary.fromRow(row(status: 'no_driver'))!.amountDue, 0);
    expect(RideSummary.fromRow({...row(status: 'completed'), 'final_total_minor': 12000})!.amountDue, 12000);
  });

  test('ride detail', () {
    final d = RideDetail.fromJson({
      ...row(status: 'en_route'),
      'side': 'customer',
      'lines': [
        {'label': 'Fare', 'amount_minor': 10000, 'kind': 'service'},
        {'label': 'HST 13%', 'amount_minor': 1300, 'kind': 'tax'},
      ],
      'cancel_fee_minor': 2500,
      'free_cancel_minutes': 60,
      'chauffeur': {'name': 'Robin', 'lat': 43.68, 'lng': -79.6},
      'vehicle': {'make': 'GMC', 'model': 'Yukon Denali', 'colour': 'Black', 'plate': 'WXYZ987'},
      'events': [
        {'at': '2026-12-05T23:40:00+00:00', 'status': 'searching', 'note': 'Booked.'},
        {'at': 'garbage', 'status': 'offered', 'note': 'dropped'},
      ],
    })!;
    expect(d.chauffeurName, 'Robin');
    expect(d.vehicle!.line, 'Black GMC Yukon Denali · WXYZ987');
    expect(d.events.map((e) => e.note), ['Booked.']);
    expect(d.lines.length, 2);
    expect(RideDetail.fromJson({...row(), 'side': 'customer', 'lines': [{'label': 1}]}), isNull);
  });

  test('cancel terms, offers, chauffeur, rates', () {
    expect(CancelTerms.fromJson({'can_cancel': true, 'fee_minor': 0, 'message': 'Cancelling now is free.'})!.fee, 0);
    expect(CancelTerms.fromJson({'can_cancel': 'yes', 'fee_minor': 0, 'message': 'x'}), isNull);
    expect(Offer.fromRow({'id': 'o', 'ride_id': 'r', 'status': 'pending', 'expires_at': '2026-12-05T12:00:00Z'}), isNotNull);
    expect(Offer.fromRow({'id': 'o', 'ride_id': 'r', 'status': 'declined', 'expires_at': '2026-12-05T12:00:00Z'}), isNull);
    expect(ChauffeurMe.fromRow({'id': 'c', 'display_name': 'Sam', 'approved': true, 'online': false})!.online, isFalse);
    final rate = {for (final k in Rate.editable) k: 1, 'category': 'prestige', 'active': true};
    expect(Rate.fromRow(rate)!.category, Category.prestige);
    expect(Rate.fromRow({...rate, 'base_minor': 1.5}), isNull);
  });

  test('a draft is sent with only what applies to it', () {
    const a = Place('A', 'a st', 43.0, -79.0), b = Place('B', 'b st', 43.1, -79.1);
    expect(draftToJson(BookingDraft(pickup: a, dropoff: b)), {
      'category': 'black_suv', 'kind': 'trip', 'mode': 'now', 'pickup': a.toJson(), 'dropoff': b.toJson(),
      'passengers': 1, 'bags': 0,
    });
    final h = draftToJson(BookingDraft(pickup: a, dropoff: b, kind: BookingKind.hourly, hours: 3, mode: BookingMode.reserve,
        pickupAt: DateTime.utc(2026, 12, 6, 0)));
    expect(h.containsKey('dropoff'), isFalse);
    expect(h['pickup_at'], '2026-12-06T00:00:00.000Z');
    expect(h['hours'], 3);
  });

  // The database is the source of truth: if it changes a sentence, a status, a column or a function this package
  // relies on, this fails instead of the apps quietly drifting.
  group('agrees with the database', () {
    final sql = File('../../supabase/migrations/20261205100000_rides.sql').readAsStringSync();
    test('statuses and car classes', () {
      final m = RegExp(r"create type public\.ride_status as enum\s*\(([^)]*)\)").firstMatch(sql)!;
      final dbStatuses = RegExp(r"'(\w+)'").allMatches(m.group(1)!).map((x) => x.group(1)).toList();
      expect(dbStatuses, RideStatus.values.map((s) => s.db).toList());
      for (final c in Category.values) {
        expect(sql, contains("('${c.db}', '${c.label}', ${c.seats}, ${c.bags},"), reason: c.db);
      }
    });
    test('the same sentences as the app\'s own checks', () {
      for (final s in [
        'Choose a pickup.', 'Choose a destination.', 'Pickup and destination are the same place.',
        'At least one passenger.', 'seats up to %s. Choose Group for more passengers.', 'takes up to %s bags.',
        'by the hour has a %s-hour minimum.', 'Choose a date and time.',
        'Reservations need at least %s minutes. Choose Ride now for sooner.',
      ]) {
        expect(sql, contains(s));
      }
      expect(sql, contains('reserve_notice_minutes int not null default ${reserveNotice.inMinutes}'));
      for (final e in minHoursByCategory.entries) {
        expect(RegExp("\\('${e.key.db}', '[^']+', \\d+, \\d+, \\d+, \\d+, \\d+, \\d+, \\d+, ${e.value},").hasMatch(sql), isTrue,
            reason: '${e.key.db} minimum hours');
      }
    });
    test('the fields the apps read are the ones the functions return', () {
      for (final k in ['lines', 'subtotal_minor', 'tax_minor', 'total_minor', 'km', 'minutes', 'cancel_fee_minor',
          'free_cancel_minutes', 'pickup_at', 'errors', 'side', 'chauffeur', 'vehicle', 'customer_first_name', 'events',
          'final_total_minor', 'cancellation_charged_minor', 'can_cancel', 'fee_minor', 'message']) {
        expect(sql, contains("'$k'"), reason: k);
      }
      for (final f in Rate.editable) {
        expect(sql, contains("'$f'"), reason: 'admin_set_rate accepts $f');
      }
    });
  });
}
