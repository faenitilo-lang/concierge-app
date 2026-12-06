import 'booking_check.dart';
import 'category.dart';
import 'rides.dart' show placeFromJson;
import 'toronto_time.dart';
import 'travel.dart' show ListingKind;

/// The concierge chat and BottlesUp events. Read from `my_chat`, `send_chat`, `upcoming_events`, `ride_event` and the
/// desk's `admin_chats`, `admin_chat` and `admin_events`; tolerant like the other readers (a row that cannot be trusted
/// is dropped). The database decides who answers, what a suggestion may carry and which rides an event change flags.

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _int(Object? v) => v is int ? v : (v is num && v == v.roundToDouble() ? v.toInt() : null);
DateTime? _at(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;
List<T> _list<T>(Object? v, T? Function(Object?) read) => [for (final x in (v is List ? v : const [])) ?read(x)];

enum ChatSender {
  customer('customer'),
  concierge('concierge'),
  desk('desk'),
  system('system');

  const ChatSender(this.db);
  final String db;
  static ChatSender? fromDb(Object? v) {
    for (final s in values) {
      if (s.db == v) return s;
    }
    return null;
  }
}

enum SuggestionKind { ride, journey, stays, travel }

/// What the concierge prepared: a screen the app opens filled in. The customer checks it and books it there; a
/// suggestion never books anything by itself.
class ChatSuggestion {
  const ChatSuggestion(this.kind, {this.pickup, this.dropoff, this.pickupAt, this.category, this.passengers,
      this.eventId, this.listingKind, this.flight = false});
  final SuggestionKind kind;
  final Place? pickup, dropoff;
  final DateTime? pickupAt;
  final Category? category;
  final int? passengers;
  final String? eventId;
  final ListingKind? listingKind;

  /// For travel: a flight (true) or a hotel (false).
  final bool flight;

  /// The button's words.
  String get action => switch (kind) {
        SuggestionKind.ride => eventId != null ? 'Open the ride to the event' : 'Open the ride',
        SuggestionKind.journey => 'Ask for a quote',
        SuggestionKind.stays => switch (listingKind) {
            ListingKind.yacht => 'See yacht charters',
            ListingKind.villa => 'See villas',
            ListingKind.residence => 'See private residences',
            null => 'See places to stay',
          },
        SuggestionKind.travel => flight ? 'Ask for a flight' : 'Ask for a hotel',
      };

  /// A ride draft with what the concierge filled in (a reservation; the rest is the customer's to choose).
  BookingDraft toDraft() => BookingDraft(
        mode: BookingMode.reserve,
        category: category ?? Category.standard,
        pickup: pickup,
        dropoff: dropoff,
        pickupAt: pickupAt,
        passengers: passengers != null && passengers! <= (category ?? Category.standard).seats ? passengers! : 1,
      );

  /// Null for a suggestion this app cannot open (a newer server, or a field it cannot trust).
  static ChatSuggestion? fromJson(Object? j) {
    if (j is! Map) return null;
    switch (j['kind']) {
      case 'ride':
        final pickup = j.containsKey('pickup') ? placeFromJson(j['pickup']) : null;
        final dropoff = j.containsKey('dropoff') ? placeFromJson(j['dropoff']) : null;
        if ((j.containsKey('pickup') && pickup == null) || (j.containsKey('dropoff') && dropoff == null)) return null;
        final category = j.containsKey('category') ? Category.fromDb(j['category'] as String?) : null;
        if (j.containsKey('category') && category == null) return null;
        final passengers = _int(j['passengers']);
        if (j.containsKey('passengers') && (passengers == null || passengers < 1 || passengers > 60)) return null;
        final at = j.containsKey('pickup_at') ? _at(j['pickup_at']) : null;
        if (j.containsKey('pickup_at') && at == null) return null;
        return ChatSuggestion(SuggestionKind.ride, pickup: pickup, dropoff: dropoff, pickupAt: at, category: category,
            passengers: passengers, eventId: _str(j['event_id']));
      case 'journey':
        return const ChatSuggestion(SuggestionKind.journey);
      case 'stays':
        final k = ListingKind.fromDb(j['listing_kind']);
        if (j.containsKey('listing_kind') && k == null) return null;
        return ChatSuggestion(SuggestionKind.stays, listingKind: k);
      case 'travel':
        final t = j['travel_kind'];
        if (t != 'hotel' && t != 'flight') return null;
        return ChatSuggestion(SuggestionKind.travel, flight: t == 'flight');
      default:
        return null;
    }
  }
}

class ChatMessage {
  const ChatMessage({required this.id, required this.seq, required this.sender, required this.body,
      required this.createdAt, this.suggestion, this.author});
  final String id, body;
  final int seq;
  final ChatSender sender;
  final DateTime createdAt;
  final ChatSuggestion? suggestion;

  /// The desk member's first name (desk lines only; may be empty).
  final String? author;

  /// Who wrote it, as shown above the line.
  String get who => switch (sender) {
        ChatSender.customer => 'You',
        ChatSender.concierge => 'Concierge',
        ChatSender.desk => author == null || author!.isEmpty ? 'The desk' : '${author!} at the desk',
        ChatSender.system => '',
      };

  static ChatMessage? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), seq = _int(j['seq']), sender = ChatSender.fromDb(j['sender']);
    final body = _str(j['body']), at = _at(j['created_at']);
    if (id == null || seq == null || sender == null || body == null || at == null) return null;
    return ChatMessage(id: id, seq: seq, sender: sender, body: body, createdAt: at,
        suggestion: sender == ChatSender.concierge ? ChatSuggestion.fromJson(j['suggestion']) : null,
        author: j['author'] is String ? j['author'] as String : null);
  }

  static List<ChatMessage> listFrom(Object? rows) {
    final out = _list(rows, fromJson)..sort((a, b) => a.seq.compareTo(b.seq));
    return out;
  }
}

/// The customer's conversation (`my_chat`): the newest messages, oldest first, and whether there are older ones.
class ChatPage {
  const ChatPage({required this.withDesk, required this.messages, required this.more});
  final bool withDesk, more;
  final List<ChatMessage> messages;

  /// Who answers now, in a line under the title.
  String get answeredBy => withDesk ? 'A person at the desk answers here.' : 'The concierge answers; ask for a person any time.';

  static ChatPage? fromJson(Object? j) {
    if (j is! Map || j['with_desk'] is! bool) return null;
    return ChatPage(withDesk: j['with_desk'] as bool, messages: ChatMessage.listFrom(j['messages']),
        more: j['more'] == true);
  }

  /// Older messages put before these ones (a message already here is not repeated).
  ChatPage withOlder(ChatPage older) {
    final have = {for (final m in messages) m.id};
    return ChatPage(withDesk: withDesk, more: older.more,
        messages: [for (final m in older.messages) if (!have.contains(m.id)) m, ...messages]);
  }
}

/// A BottlesUp event, as the desk typed it in.
class BottlesUpEvent {
  const BottlesUpEvent({required this.id, required this.title, required this.venue, required this.place,
      required this.startsAt, required this.endsAt, this.url, this.active = true, this.linkedRides});
  final String id, title, venue;
  final Place place;
  final DateTime startsAt, endsAt;
  final String? url;
  final bool active;

  /// The desk only: how many rides still to come are linked to it.
  final int? linkedRides;

  /// "Tue, Dec 8 · 10:00 PM ET to 3:00 AM"
  String get whenText {
    final s = TorontoTime.format(startsAt), e = TorontoTime.format(endsAt);
    final sameDay = s.split(' · ').first == e.split(' · ').first;
    return '$s to ${sameDay ? e.split(' · ').last : e}';
  }

  /// A ride whose pickup is within 12 hours of the event (the database's rule for linking).
  bool isAround(DateTime pickupAt) =>
      !pickupAt.isBefore(startsAt.subtract(const Duration(hours: 12))) &&
      !pickupAt.isAfter(endsAt.add(const Duration(hours: 12)));

  static BottlesUpEvent? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), title = _str(j['title']), venue = _str(j['venue']), place = placeFromJson(j['place']);
    final s = _at(j['starts_at']), e = _at(j['ends_at']);
    if (id == null || title == null || venue == null || place == null || s == null || e == null || !e.isAfter(s)) {
      return null;
    }
    final url = _str(j['url']);
    return BottlesUpEvent(id: id, title: title, venue: venue, place: place, startsAt: s, endsAt: e,
        url: url != null && url.startsWith('https://') ? url : null, active: j['active'] != false,
        linkedRides: _int(j['linked_rides']));
  }

  static List<BottlesUpEvent> listFrom(Object? rows) => _list(rows, fromJson);
}

/// The event a ride is for (`ride_event`), and what changed since the customer last looked.
class RideEventLink {
  const RideEventLink({required this.event, required this.needsReview, this.wasStartsAt, this.wasAddress,
      this.takenDown = false});
  final BottlesUpEvent event;
  final bool needsReview, takenDown;
  final DateTime? wasStartsAt;
  final String? wasAddress;

  /// What changed, in sentences (empty when nothing did). The ride itself is never changed by an event.
  List<String> get changes => [
        if (takenDown) 'This event has been taken down. Check whether you still need the ride.',
        if (wasStartsAt != null)
          'The event now starts ${TorontoTime.format(event.startsAt)} (it was ${TorontoTime.format(wasStartsAt!)}).',
        if (wasAddress != null) 'The event has moved to ${event.place.address} (it was at $wasAddress).',
      ];

  static RideEventLink? fromJson(Object? j) {
    if (j is! Map) return null;
    final e = BottlesUpEvent.fromJson(j['event']);
    if (e == null) return null;
    return RideEventLink(event: e, needsReview: j['needs_review'] == true, wasStartsAt: _at(j['was_starts_at']),
        wasAddress: _str(j['was_address']), takenDown: j['taken_down'] == true);
  }
}

/// A conversation in the desk's list (`admin_chats`).
class ChatThreadSummary {
  const ChatThreadSummary({required this.id, required this.withDesk, required this.lastMessageAt, this.waitingSince,
      this.customerName, this.customerEmail, this.last});
  final String id;
  final bool withDesk;
  final DateTime lastMessageAt;
  final DateTime? waitingSince;
  final String? customerName, customerEmail;
  final ChatMessage? last;

  bool get waiting => withDesk && waitingSince != null;
  String get who => customerName ?? customerEmail ?? 'A customer';

  static ChatThreadSummary? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']), last = _at(j['last_message_at']);
    if (id == null || last == null || j['with_desk'] is! bool) return null;
    return ChatThreadSummary(id: id, withDesk: j['with_desk'] as bool, lastMessageAt: last,
        waitingSince: _at(j['waiting_since']), customerName: _str(j['customer_name']),
        customerEmail: _str(j['customer_email']), last: ChatMessage.fromJson(j['last']));
  }

  static List<ChatThreadSummary> listFrom(Object? rows) => _list(rows, fromJson);
}

/// One conversation as the desk reads it (`admin_chat`).
class DeskChat {
  const DeskChat({required this.id, required this.withDesk, required this.messages, this.waitingSince,
      this.customerName, this.customerEmail});
  final String id;
  final bool withDesk;
  final DateTime? waitingSince;
  final String? customerName, customerEmail;
  final List<ChatMessage> messages;

  String get who => customerName ?? customerEmail ?? 'A customer';

  static DeskChat? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['id']);
    if (id == null || j['with_desk'] is! bool) return null;
    return DeskChat(id: id, withDesk: j['with_desk'] as bool, waitingSince: _at(j['waiting_since']),
        customerName: _str(j['customer_name']), customerEmail: _str(j['customer_email']),
        messages: ChatMessage.listFrom(j['messages']));
  }
}

/// What the desk sends to `admin_save_event` (only the fields the database accepts).
Map<String, Object?> eventSaveJson({String? id, required String title, required String venue, required Place place,
        required DateTime startsAt, required DateTime endsAt, String? url, bool active = true}) =>
    {
      if (id != null) 'id': id,
      'title': title.trim(),
      'venue': venue.trim(),
      'place': place.toJson(),
      'starts_at': startsAt.toUtc().toIso8601String(),
      'ends_at': endsAt.toUtc().toIso8601String(),
      'url': url == null || url.trim().isEmpty ? null : url.trim(),
      'active': active,
    };

/// What stops the event form, in the database's words (it checks again). Null: it may be sent.
String? eventProblem({required String title, required String venue, required Place? place, required DateTime? startsAt,
    required DateTime? endsAt, String? url}) {
  final t = title.trim().length, v = venue.trim().length;
  if (t < 3 || t > 120) return 'Give the event a title (3 to 120 characters).';
  if (v < 2 || v > 120) return 'Name the venue (2 to 120 characters).';
  if (place == null) return 'Choose where the event is.';
  if (startsAt == null || endsAt == null) return 'Set when it starts and ends.';
  if (!endsAt.isAfter(startsAt) || endsAt.difference(startsAt) > const Duration(days: 3)) {
    return 'It ends after it starts, within 3 days.';
  }
  final u = url?.trim() ?? '';
  if (u.isNotEmpty && (!RegExp(r'^https://\S{3,}$').hasMatch(u) || u.length > 308)) {
    return 'The link starts with https:// (or leave it empty).';
  }
  return null;
}

/// The longest message a customer may send (the database's limit).
const chatMaxLength = 2000;
