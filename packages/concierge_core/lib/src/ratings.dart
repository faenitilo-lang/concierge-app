import 'category.dart';

// Ratings of finished rides (`rate_ride`, `my_rating_summary`, `admin_ratings`). The database decides who may rate,
// until when, and what each side sees; these only read the answers and check a rating before it is sent.

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _int(Object? v) => v is int ? v : (v is num && v == v.roundToDouble() ? v.toInt() : null);
double? _dbl(Object? v) => v is num ? v.toDouble() : null;
DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;

/// The same limits as `rate_ride`.
const ratingCommentMax = 500;

/// What is wrong with a rating before it is sent, in the database's words; null when it may be sent.
String? ratingProblem(int? stars, String comment) {
  if (stars == null || stars < 1 || stars > 5) return 'Choose 1 to 5 stars.';
  if (comment.trim().length > ratingCommentMax) return 'The comment can be up to 500 characters.';
  return null;
}

/// What the stars mean, said next to them.
String starsLabel(int stars) => switch (stars) {
      1 => 'Poor',
      2 => 'Below what we promise',
      3 => 'Fine',
      4 => 'Very good',
      5 => 'Excellent',
      _ => '',
    };

/// The rating on a ride's page: the customer's own, or for the desk with its follow-up.
class RideRating {
  const RideRating({required this.stars, required this.ratedAt, this.comment, this.followedUpAt, this.followUpNote});
  final int stars;
  final DateTime ratedAt;
  final String? comment, followUpNote;
  final DateTime? followedUpAt;

  static RideRating? fromJson(Object? j) {
    if (j is! Map) return null;
    final stars = _int(j['stars']), at = _time(j['rated_at']);
    if (stars == null || stars < 1 || stars > 5 || at == null) return null;
    return RideRating(stars: stars, ratedAt: at, comment: _str(j['comment']), followedUpAt: _time(j['followed_up_at']),
        followUpNote: _str(j['follow_up_note']));
  }
}

/// A chauffeur's own standing. The average and the spread come only once there are enough ratings (`floor`).
class RatingSummary {
  const RatingSummary({required this.count, required this.floor, this.average, this.stars, this.last90Days});
  final int count, floor;
  final double? average;

  /// How many ratings of 1, 2, 3, 4 and 5 stars.
  final List<int>? stars;
  final int? last90Days;

  bool get shown => average != null;

  /// What the Partner app says under the heading.
  String get sentence => shown
      ? '${average!.toStringAsFixed(1)} out of 5 from $count ${count == 1 ? 'rating' : 'ratings'}'
          '${last90Days == null ? '' : ' ($last90Days in the last 90 days)'}.'
      : count == 0
          ? 'No ratings yet. Customers can rate a ride for 7 days after it ends.'
          : '$count of $floor ratings so far. Your average shows once there are $floor, so no customer can be '
              'recognised.';

  static RatingSummary? fromJson(Object? j) {
    if (j is! Map) return null;
    final count = _int(j['count']), floor = _int(j['floor']);
    if (count == null || floor == null) return null;
    final s = j['stars'];
    final stars = s is List && s.length == 5 && s.every((x) => _int(x) != null) ? [for (final x in s) _int(x)!] : null;
    return RatingSummary(count: count, floor: floor, average: _dbl(j['average']), stars: stars,
        last90Days: _int(j['last_90_days']));
  }
}

/// A rating on the desk's list.
class DeskRating {
  const DeskRating({required this.rideId, required this.stars, required this.ratedAt, required this.pickupAt,
      required this.pickup, this.dropoff, this.category, this.comment, this.customerName, this.chauffeurName,
      this.followedUpAt, this.followUpNote});
  final String rideId, pickup;
  final int stars;
  final DateTime ratedAt, pickupAt;
  final String? dropoff, comment, customerName, chauffeurName, followUpNote;
  final Category? category;
  final DateTime? followedUpAt;

  bool get low => stars <= 3;
  bool get waiting => low && followedUpAt == null;
  String get title => dropoff == null ? pickup : '$pickup → $dropoff';

  static DeskRating? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['ride_id']), stars = _int(j['stars']), at = _time(j['rated_at']), pickupAt = _time(j['pickup_at']);
    final pickup = _str(j['pickup']);
    if (id == null || stars == null || stars < 1 || stars > 5 || at == null || pickupAt == null || pickup == null) {
      return null;
    }
    return DeskRating(rideId: id, stars: stars, ratedAt: at, pickupAt: pickupAt, pickup: pickup,
        dropoff: _str(j['dropoff']), category: Category.fromDb(_str(j['category'])), comment: _str(j['comment']),
        customerName: _str(j['customer_name']), chauffeurName: _str(j['chauffeur_name']),
        followedUpAt: _time(j['followed_up_at']), followUpNote: _str(j['follow_up_note']));
  }
}

/// A chauffeur's standing as the desk sees it.
class ChauffeurStanding {
  const ChauffeurStanding(this.name, this.count, this.average, this.low);
  final String name;
  final int count, low;
  final double average;
  static ChauffeurStanding? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = _str(j['name']), count = _int(j['count']), avg = _dbl(j['average']), low = _int(j['low']);
    if (name == null || count == null || avg == null || low == null) return null;
    return ChauffeurStanding(name, count, avg, low);
  }
}

class DeskRatings {
  const DeskRatings(this.ratings, this.chauffeurs);
  final List<DeskRating> ratings;
  final List<ChauffeurStanding> chauffeurs;
  static DeskRatings fromJson(Object? j) {
    final m = j is Map ? j : const {};
    return DeskRatings(
      [for (final r in (m['ratings'] is List ? m['ratings'] as List : const [])) ?DeskRating.fromJson(r)],
      [for (final c in (m['chauffeurs'] is List ? m['chauffeurs'] as List : const [])) ?ChauffeurStanding.fromJson(c)],
    );
  }
}
