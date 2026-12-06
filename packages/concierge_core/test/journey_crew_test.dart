import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

Map<String, Object?> car([String plate = 'JRNY01']) =>
    {'make': 'GMC', 'model': 'Yukon', 'colour': 'Black', 'plate': plate, 'seats': 6};

Map<String, Object?> offerRow({Map<String, Object?> extra = const {}}) => {
      'id': 'jd-1',
      'status': 'offered',
      'occasion': 'wedding',
      'category': 'black_suv',
      'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave', 'lat': 43.67, 'lng': -79.39},
      'dropoff': {'label': 'Pearson Airport', 'address': '6301 Silver Dart Dr', 'lat': 43.68, 'lng': -79.62},
      'starts_at': '2026-12-16T15:00:00+00:00',
      'ends_at': '2026-12-16T21:00:00+00:00',
      'passengers': 8,
      'bags': 2,
      'vehicles': 2,
      'notes': 'Two black SUVs for the bridal party, ribbons please.',
      'customer_first_name': 'Avery',
      'car': car(),
      'crew': ['Sam', 7, ''],
      ...extra,
    };

void main() {
  test('a car reads colour, make, model and plate; what is missing is left out', () {
    expect(carText(car()), 'Black GMC Yukon · JRNY01');
    expect(carText({'plate': 'X1'}), 'X1');
    expect(carText({'make': 'GMC', 'model': 'Yukon'}), 'GMC Yukon');
    expect(carText({}), isNull);
    expect(carText(null), isNull);
    expect(carText('car'), isNull);
  });

  test('crew states: offered and accepted hold a car', () {
    expect(CrewStatus.fromDb('accepted'), CrewStatus.accepted);
    expect(CrewStatus.fromDb('lost'), isNull);
    expect([for (final s in CrewStatus.values) if (s.taken) s], [CrewStatus.offered, CrewStatus.accepted]);
    expect(CrewStatus.withdrawn.label, 'Taken back');
  });

  test('a journey lists its chauffeurs and how many cars are still open', () {
    final j = Journey.fromJson({
      'id': 'j1', 'occasion': 'wedding', 'status': 'booked',
      'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave', 'lat': 43.67, 'lng': -79.39},
      'starts_at': '2026-12-16T15:00:00Z', 'passengers': 8, 'bags': 2, 'vehicles': 3, 'notes': 'Two black SUVs please.',
      'quotes': [],
      'chauffeurs': [
        {'id': 'd1', 'name': 'Sam', 'status': 'accepted', 'car': car()},
        {'id': 'd2', 'name': 'Robin', 'status': 'declined', 'decline_reason': 'Away.', 'car': car('B')},
        {'id': 'd3', 'name': 'Lee', 'status': 'offered', 'car': car('C')},
        {'name': 'Nobody', 'status': 'lost'},
        {'status': 'accepted'},
      ],
    })!;
    expect([for (final d in j.chauffeurs) '${d.name}:${d.status.db}'], ['Sam:accepted', 'Robin:declined', 'Lee:offered']);
    expect(j.chauffeurs[1].declineReason, 'Away.');
    expect(j.chauffeurs[0].car, 'Black GMC Yukon · JRNY01');
    expect(j.chauffeurs[0].id, 'd1');
    expect(j.carsOpen, 1, reason: 'three cars: Sam and Lee hold two');
    final none = Journey.fromJson({
      'id': 'j1', 'occasion': 'wedding', 'status': 'booked',
      'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave', 'lat': 43.67, 'lng': -79.39},
      'starts_at': '2026-12-16T15:00:00Z', 'passengers': 8, 'bags': 2, 'vehicles': 2, 'notes': 'Two black SUVs please.',
      'quotes': [],
    })!;
    expect(none.chauffeurs, isEmpty);
    expect(none.carsOpen, 2);
  });

  test('desk candidates need a name and a car; facts say what matters', () {
    final c = JourneyCandidate.listFrom([
      {'chauffeur_id': 'c1', 'display_name': 'Sam', 'vehicle': car(), 'available': true, 'pending': true},
      {'chauffeur_id': 'c2', 'display_name': 'Robin', 'vehicle': car('B'), 'declined': true},
      {'chauffeur_id': 'c3', 'display_name': 'Lee', 'vehicle': null},
      {'display_name': 'Kai', 'vehicle': car()},
      'junk',
    ]);
    expect([for (final x in c) x.name], ['Sam', 'Robin']);
    expect(c[0].facts, 'Black GMC Yukon · JRNY01 · works then · has it now');
    expect(c[1].facts, 'Black GMC Yukon · B · declined earlier');
    expect(c[0].chauffeurId, 'c1');
  });

  test('a chauffeur\'s journey offer: what they need, and nothing that cannot be trusted', () {
    final o = JourneyOffer.fromJson(offerRow())!;
    expect(o.title, 'Yorkville Avenue → Pearson Airport');
    expect(o.status, CrewStatus.offered);
    expect(o.category, Category.blackSuv);
    expect(o.customerFirstName, 'Avery');
    expect(o.car, 'Black GMC Yukon · JRNY01');
    expect(o.crew, ['Sam'], reason: 'only names');
    expect(o.startsAt, DateTime.utc(2026, 12, 16, 15));
    expect(o.endsAt, DateTime.utc(2026, 12, 16, 21));
    expect((o.passengers, o.bags, o.vehicles), (8, 2, 2));
    expect(o.when, 'Wed, Dec 16 · 10:00 AM to 4:00 PM ET');
    expect(o.party, '8 passengers · 2 bags · ${Category.blackSuv.label} · 2 cars');
    final one = JourneyOffer.fromJson(offerRow(extra: {'ends_at': null, 'passengers': 1, 'bags': 1, 'vehicles': 1,
        'category': null}))!;
    expect(one.when, 'Wed, Dec 16 · 10:00 AM ET · no end time given (four hours are kept free)');
    expect(one.party, '1 passenger · 1 bag');
    final w = JourneyOffer.fromJson(offerRow(extra: {'status': 'withdrawn', 'withdrawn_reason': 'Changed car.',
        'dropoff': null, 'crew': null}))!;
    expect(w.withdrawnReason, 'Changed car.');
    expect(w.title, 'Wedding · from Yorkville Avenue');
    expect(w.crew, isEmpty);
    for (final k in ['id', 'status', 'occasion', 'pickup', 'starts_at', 'passengers', 'bags', 'vehicles', 'notes']) {
      expect(JourneyOffer.fromJson(offerRow(extra: {k: null})), isNull, reason: k);
    }
    expect(JourneyOffer.fromJson(offerRow(extra: {'status': 'gone'})), isNull);
    expect(JourneyOffer.listFrom([offerRow(), 'x', offerRow(extra: {'id': null})]), hasLength(1));
  });
}
