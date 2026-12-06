import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

Map<String, Object?> row(String id, {Object? km = 1.25, bool online = true}) => {
      'chauffeur_id': id, 'display_name': 'Name $id', 'online': online, 'available': false, 'km': km,
      'vehicle': {'make': 'GMC', 'model': 'Yukon', 'colour': 'Black', 'plate': 'ABCD123', 'seats': 6},
      'pending': false, 'declined': false,
    };

void main() {
  test('reads the candidates in order and drops what it cannot trust', () {
    final list = RideCandidate.listFrom([
      row('a'),
      row('b', km: null, online: false),
      {...row('c'), 'km': '3'},
      {...row('d'), 'vehicle': null},
      {...row('e'), 'display_name': ''},
      {...row('f')}..remove('chauffeur_id'),
      'not a row',
    ]);
    expect([for (final c in list) c.chauffeurId], ['a', 'b']);
    expect(list.first.name, 'Name a');
    expect(list.first.km, 1.25);
    expect(list.first.car, 'Black GMC Yukon · ABCD123');
    expect(list[1].km, isNull);
    expect(RideCandidate.listFrom(null), isEmpty);
    expect(RideCandidate.listFrom({'a': 1}), isEmpty);
  });

  test('the car without some of its details', () {
    final c = RideCandidate.fromJson({...row('a'), 'vehicle': {'make': 'GMC', 'model': 'Yukon', 'colour': ''}})!;
    expect(c.car, 'GMC Yukon');
    expect(RideCandidate.fromJson({...row('a'), 'vehicle': {'plate': 'P1'}})!.car, 'P1');
    expect(RideCandidate.fromJson({...row('a'), 'km': 2})!.km, 2.0);
  });

  test('what the desk reads', () {
    expect(RideCandidate.fromJson(row('a'))!.facts, 'Online · 1.3 km away');
    expect(RideCandidate.fromJson({...row('a', km: null, online: false), 'available': true, 'pending': true,
      'declined': true})!.facts, 'Offline · works then · position not known · has the offer now · declined earlier');
    final c = RideCandidate.fromJson(row('a'))!;
    expect([c.online, c.available, c.pending, c.declined], [true, false, false, false]);
  });
}
