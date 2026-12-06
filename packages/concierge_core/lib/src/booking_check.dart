import 'category.dart';
import 'money.dart';

/// A ride as the customer is filling it in.
class BookingDraft {
  BookingDraft({this.mode = BookingMode.now, this.kind = BookingKind.trip, this.category = Category.standard,
      this.pickup, this.dropoff, this.pickupAt, this.hours, this.passengers = 1, this.bags = 0,
      this.businessAccountId, this.creditMinor = 0, this.note = ''});
  BookingMode mode;
  BookingKind kind;
  Category category;
  Place? pickup, dropoff;

  /// For a reservation: the instant chosen (already converted from Toronto time).
  DateTime? pickupAt;
  int? hours;
  int passengers, bags;

  /// Bill this ride to a business account (null: the customer's own).
  String? businessAccountId;

  /// Wallet credit the customer chose to put towards this ride (0: none). Never with a business account.
  Minor creditMinor;

  /// For the chauffeur (optional): a flight number, the name for the sign, a child seat.
  String note;
}

enum BookingMode { now, reserve }

enum BookingKind { trip, hourly }

/// A place with coordinates (from the address search).
class Place {
  const Place(this.label, this.address, this.lat, this.lng);
  final String label, address;
  final double lat, lng;
  Map<String, Object> toJson() => {'label': label, 'address': address, 'lat': lat, 'lng': lng};
}

/// Hourly minimums and notice, the same numbers the database uses (`rates` table defaults). The database checks
/// again and its answer wins; these are only to tell the customer before a call is made.
const minHoursByCategory = {Category.blackSuv: 2, Category.executive: 2, Category.prestige: 3, Category.group: 3};
const reserveNotice = Duration(minutes: 60);

/// The same limit as the database.
const rideNoteMax = 300;

/// What is wrong with a note for the chauffeur; null when it may be sent.
String? rideNoteProblem(String note) =>
    note.trim().length > rideNoteMax ? 'The note can be up to 300 characters.' : null;

/// What stops this booking, in the words shown to the customer. Empty: it may be sent for a price.
List<String> bookingProblems(BookingDraft d, {DateTime? now}) {
  final out = <String>[];
  final c = d.category;
  if (d.pickup == null) out.add('Choose a pickup.');
  final note = rideNoteProblem(d.note);
  if (note != null) out.add(note);
  if (d.kind == BookingKind.trip && d.dropoff == null) out.add('Choose a destination.');
  if (d.kind == BookingKind.trip && d.pickup != null && d.dropoff != null && d.pickup!.address == d.dropoff!.address) {
    out.add('Pickup and destination are the same place.');
  }
  if (d.passengers < 1) out.add('At least one passenger.');
  if (d.passengers > c.seats) out.add('${c.label} seats up to ${c.seats}. Choose Group for more passengers.');
  if (d.bags > c.bags) out.add('${c.label} takes up to ${c.bags} bags.');
  final minH = minHoursByCategory[c]!;
  if (d.kind == BookingKind.hourly && (d.hours == null || d.hours! < minH)) {
    out.add('${c.label} by the hour has a $minH-hour minimum.');
  }
  if (d.mode == BookingMode.reserve) {
    if (d.pickupAt == null) {
      out.add('Choose a date and time.');
    } else if (d.pickupAt!.isBefore((now ?? DateTime.now()).add(reserveNotice))) {
      out.add('Reservations need at least 60 minutes. Choose Ride now for sooner.');
    }
  }
  return out;
}
