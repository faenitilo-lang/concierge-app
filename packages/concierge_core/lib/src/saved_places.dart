import 'booking_check.dart';
import 'rides.dart';

// Saved places (`save_place`, `remove_place`, `my_places`). The database decides; these read its answers and check
// a name before it is sent, in the database's words.

/// The same limits as the database.
const placeNameMax = 40;
const savedPlacesMax = 10;

/// What is wrong with a name before it is sent; null when it may be sent.
String? placeNameProblem(String name) {
  final t = name.trim();
  if (t.isEmpty) return 'Give the place a name.';
  if (t.length > placeNameMax) return 'A name can be up to 40 characters.';
  return null;
}

/// A place the customer named.
class SavedPlace {
  const SavedPlace(this.id, this.name, this.place);
  final String id, name;
  final Place place;

  /// Whether a search matches it (by its name, label or address).
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    return q.isEmpty || [name, place.label, place.address].any((s) => s.toLowerCase().contains(q));
  }

  static SavedPlace? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], name = j['name'], place = placeFromJson(j['place']);
    if (id is! String || id.isEmpty || name is! String || name.isEmpty || place == null) return null;
    return SavedPlace(id, name, place);
  }
}

/// What `my_places` answers: the saved places by name, and up to 5 recent places not saved, newest first.
class MyPlaces {
  const MyPlaces(this.saved, this.recent);
  final List<SavedPlace> saved;
  final List<Place> recent;

  bool get full => saved.length >= savedPlacesMax;

  /// The saved place with this name, any case (saving under it moves that place).
  SavedPlace? named(String name) =>
      [for (final s in saved) if (s.name.toLowerCase() == name.trim().toLowerCase()) s].firstOrNull;

  static MyPlaces fromJson(Object? j) {
    final m = j is Map ? j : const {};
    return MyPlaces(
      [for (final x in (m['saved'] is List ? m['saved'] as List : const [])) ?SavedPlace.fromJson(x)],
      [for (final x in (m['recent'] is List ? m['recent'] as List : const [])) ?placeFromJson(x)],
    );
  }
}
