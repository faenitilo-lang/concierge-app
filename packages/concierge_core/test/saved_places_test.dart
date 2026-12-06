import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

Map<String, Object?> place(String label) => {'label': label, 'address': '$label, Toronto', 'lat': 43.65, 'lng': -79.38};

void main() {
  test('a name before it is sent', () {
    expect(placeNameProblem('  '), 'Give the place a name.');
    expect(placeNameProblem('Home'), isNull);
    expect(placeNameProblem('x' * 40), isNull);
    expect(placeNameProblem(' ${'x' * 40} '), isNull);
    expect(placeNameProblem('x' * 41), 'A name can be up to 40 characters.');
    expect((placeNameMax, savedPlacesMax), (40, 10));
  });

  test('reads saved and recent places; what it cannot trust is dropped', () {
    final m = MyPlaces.fromJson({
      'saved': [
        {'id': 's1', 'name': 'Home', 'place': place('12 Elm St')},
        {'id': 's2', 'name': 'Work', 'place': {'label': 'x'}},
        {'id': '', 'name': 'Gym', 'place': place('Gym')},
        {'id': 's4', 'name': '', 'place': place('Gym')},
        'x',
      ],
      'recent': [place('Casa Loma'), {'address': 'x'}, place('Union Station')],
    });
    expect([for (final s in m.saved) s.id], ['s1']);
    expect((m.saved.single.name, m.saved.single.place.label, m.saved.single.place.address),
        ('Home', '12 Elm St', '12 Elm St, Toronto'));
    expect([for (final p in m.recent) p.label], ['Casa Loma', 'Union Station']);
    expect(MyPlaces.fromJson(null).saved, isEmpty);
    expect(MyPlaces.fromJson({'saved': 'x', 'recent': 3}).recent, isEmpty);
  });

  test('full at ten, and finding one by name in any case', () {
    final ten = MyPlaces([for (var i = 0; i < 10; i++) SavedPlace('s$i', 'Place $i', const Place('a', 'b', 1, 2))], const []);
    expect(ten.full, isTrue);
    expect(MyPlaces(ten.saved.sublist(1), const []).full, isFalse);
    expect(ten.named(' place 3 ')?.id, 's3');
    expect(ten.named('Place 30'), isNull);
  });

  test('a search matches the name, label or address', () {
    const s = SavedPlace('s1', 'Home', Place('12 Elm St', '12 Elm St, Toronto', 1, 2));
    expect(['', 'home', 'ELM', 'toronto', ' Hom '].map(s.matches), everyElement(isTrue));
    expect(s.matches('work'), isFalse);
  });
}
