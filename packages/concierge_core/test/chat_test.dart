import 'dart:io';

import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

const venue = {'label': 'The Warehouse', 'address': '132 Queens Quay E, Toronto', 'lat': 43.644, 'lng': -79.3667};

Map<String, Object?> eventRow({Map<String, Object?> over = const {}}) => {
      'id': 'e1',
      'source': 'bottlesup',
      'title': 'Winter Warehouse Night',
      'venue': 'The Warehouse',
      'place': venue,
      'starts_at': '2026-12-09T03:00:00Z',
      'ends_at': '2026-12-09T08:00:00Z',
      'url': 'https://example.com/events/winter',
      'active': true,
      ...over,
    };

Map<String, Object?> line(int seq, String sender, String body, {Object? suggestion, String? author}) => {
      'id': 'm$seq',
      'seq': seq,
      'sender': sender,
      'body': body,
      'suggestion': suggestion,
      'created_at': '2026-12-06T20:0$seq:00Z',
      'author': author,
    };

void main() {
  group('suggestions', () {
    test('a ride to an event, filled in as far as the concierge knew', () {
      final s = ChatSuggestion.fromJson({
        'kind': 'ride',
        'dropoff': venue,
        'event_id': 'e1',
        'pickup_at': '2026-12-09T02:30:00Z',
        'category': 'black_suv',
        'passengers': 4,
      })!;
      expect(s.kind, SuggestionKind.ride);
      expect(s.action, 'Open the ride to the event');
      final d = s.toDraft();
      expect(d.mode, BookingMode.reserve);
      expect(d.dropoff!.address, '132 Queens Quay E, Toronto');
      expect(d.pickup, isNull);
      expect(d.pickupAt, DateTime.utc(2026, 12, 9, 2, 30));
      expect(d.category, Category.blackSuv);
      expect(d.passengers, 4);
    });

    test('an empty ride form, and more passengers than the car seats', () {
      final s = ChatSuggestion.fromJson({'kind': 'ride'})!;
      expect(s.action, 'Open the ride');
      expect(s.toDraft().category, Category.standard);
      expect(s.toDraft().passengers, 1);
      expect(ChatSuggestion.fromJson({'kind': 'ride', 'category': 'executive', 'passengers': 5})!.toDraft().passengers, 1);
      expect(ChatSuggestion.fromJson({'kind': 'ride', 'category': 'executive', 'passengers': 3})!.toDraft().passengers, 3);
    });

    test('anything the app cannot trust drops the suggestion', () {
      for (final bad in <Object?>[
        null,
        [1],
        {'kind': 'pay'},
        {'kind': 'ride', 'pickup': {'address': 'x'}},
        {'kind': 'ride', 'dropoff': 'Union'},
        {'kind': 'ride', 'category': 'limo'},
        {'kind': 'ride', 'passengers': 0},
        {'kind': 'ride', 'passengers': 61},
        {'kind': 'ride', 'passengers': '2'},
        {'kind': 'ride', 'pickup_at': 'Saturday'},
        {'kind': 'stays', 'listing_kind': 'castle'},
        {'kind': 'travel'},
        {'kind': 'travel', 'travel_kind': 'train'},
      ]) {
        expect(ChatSuggestion.fromJson(bad), isNull, reason: '$bad');
      }
    });

    test('the other kinds and their buttons', () {
      expect(ChatSuggestion.fromJson({'kind': 'journey'})!.action, 'Ask for a quote');
      expect(ChatSuggestion.fromJson({'kind': 'stays'})!.action, 'See places to stay');
      expect(ChatSuggestion.fromJson({'kind': 'stays', 'listing_kind': 'yacht'})!.action, 'See yacht charters');
      expect(ChatSuggestion.fromJson({'kind': 'stays', 'listing_kind': 'villa'})!.action, 'See villas');
      expect(ChatSuggestion.fromJson({'kind': 'stays', 'listing_kind': 'residence'})!.action, 'See private residences');
      expect(ChatSuggestion.fromJson({'kind': 'stays', 'listing_kind': 'yacht'})!.listingKind, ListingKind.yacht);
      expect(ChatSuggestion.fromJson({'kind': 'travel', 'travel_kind': 'flight'})!.action, 'Ask for a flight');
      expect(ChatSuggestion.fromJson({'kind': 'travel', 'travel_kind': 'hotel'})!.action, 'Ask for a hotel');
    });
  });

  group('messages', () {
    test('read in order; only the concierge carries a suggestion; the desk is named', () {
      final page = ChatPage.fromJson({
        'with_desk': false,
        'more': true,
        'messages': [
          line(2, 'concierge', 'Here is a ride.', suggestion: {'kind': 'journey'}),
          line(1, 'customer', 'A car?', suggestion: {'kind': 'journey'}),
          line(3, 'desk', 'Morgan here.', author: 'Morgan'),
          line(4, 'desk', 'Still here.', author: ''),
          line(5, 'system', 'You asked for a person.'),
          {'id': 'bad', 'seq': 6, 'sender': 'robot', 'body': 'x', 'created_at': '2026-12-06T20:00:00Z'},
          {'id': 'bad2', 'seq': 7, 'sender': 'customer', 'body': '', 'created_at': '2026-12-06T20:00:00Z'},
        ],
      })!;
      expect(page.more, isTrue);
      expect([for (final m in page.messages) m.seq], [1, 2, 3, 4, 5]);
      expect(page.messages[0].suggestion, isNull);
      expect(page.messages[1].suggestion!.kind, SuggestionKind.journey);
      expect([for (final m in page.messages) m.who], ['You', 'Concierge', 'Morgan at the desk', 'The desk', '']);
      expect(page.answeredBy, 'The concierge answers; ask for a person any time.');
      expect(ChatPage.fromJson({'with_desk': true, 'messages': []})!.answeredBy, 'A person at the desk answers here.');
      expect(ChatPage.fromJson({'messages': []}), isNull);
      expect(ChatPage.fromJson({'with_desk': true})!.messages, isEmpty);
    });

    test('older messages go first, without repeats', () {
      final now = ChatPage.fromJson({'with_desk': false, 'more': true, 'messages': [line(3, 'customer', 'c'), line(4, 'customer', 'd')]})!;
      final older = ChatPage.fromJson({'with_desk': true, 'more': false, 'messages': [line(1, 'customer', 'a'), line(3, 'customer', 'c')]})!;
      final both = now.withOlder(older);
      expect([for (final m in both.messages) m.seq], [1, 3, 4]);
      expect(both.more, isFalse);
      expect(both.withDesk, isFalse, reason: 'who answers is the newest page\'s');
    });
  });

  group('events', () {
    test('read, with when it is in Toronto', () {
      final e = BottlesUpEvent.fromJson(eventRow())!;
      expect(e.place.label, 'The Warehouse');
      expect(e.whenText, 'Tue, Dec 8 · 10:00 PM ET to Wed, Dec 9 · 3:00 AM ET');
      expect(BottlesUpEvent.fromJson(eventRow(over: {'ends_at': '2026-12-09T05:00:00Z', 'starts_at': '2026-12-09T01:00:00Z'}))!
          .whenText, 'Tue, Dec 8 · 8:00 PM ET to Wed, Dec 9 · 12:00 AM ET');
      expect(BottlesUpEvent.fromJson(eventRow(over: {'starts_at': '2026-12-08T20:00:00Z', 'ends_at': '2026-12-08T23:00:00Z'}))!
          .whenText, 'Tue, Dec 8 · 3:00 PM ET to 6:00 PM ET');
      expect(e.url, 'https://example.com/events/winter');
      expect(BottlesUpEvent.fromJson(eventRow(over: {'url': 'http://example.com'}))!.url, isNull);
      expect(e.linkedRides, isNull);
      expect(BottlesUpEvent.fromJson(eventRow(over: {'linked_rides': 2}))!.linkedRides, 2);
    });

    test('rows that cannot be trusted are dropped', () {
      for (final over in <Map<String, Object?>>[
        {'id': null},
        {'title': ''},
        {'place': {'address': 'x'}},
        {'starts_at': 'soon'},
        {'ends_at': '2026-12-09T03:00:00Z'},
      ]) {
        expect(BottlesUpEvent.fromJson(eventRow(over: over)), isNull, reason: '$over');
      }
      expect(BottlesUpEvent.listFrom([eventRow(), 1, eventRow(over: {'title': ''})]).length, 1);
    });

    test('a ride is around an event from 12 hours before to 12 hours after', () {
      final e = BottlesUpEvent.fromJson(eventRow())!;
      expect(e.isAround(DateTime.utc(2026, 12, 8, 15)), isTrue);
      expect(e.isAround(DateTime.utc(2026, 12, 8, 14, 59)), isFalse);
      expect(e.isAround(DateTime.utc(2026, 12, 9, 20)), isTrue);
      expect(e.isAround(DateTime.utc(2026, 12, 9, 20, 1)), isFalse);
    });

    test('what changed for a linked ride', () {
      final same = RideEventLink.fromJson({'event': eventRow(), 'needs_review': false})!;
      expect(same.changes, isEmpty);
      final moved = RideEventLink.fromJson({
        'event': eventRow(over: {'starts_at': '2026-12-09T04:00:00Z'}),
        'needs_review': true,
        'was_starts_at': '2026-12-09T03:00:00Z',
        'was_address': '220 King St W, Toronto',
        'taken_down': true,
      })!;
      expect(moved.needsReview, isTrue);
      expect(moved.changes, [
        'This event has been taken down. Check whether you still need the ride.',
        'The event now starts Tue, Dec 8 · 11:00 PM ET (it was Tue, Dec 8 · 10:00 PM ET).',
        'The event has moved to 132 Queens Quay E, Toronto (it was at 220 King St W, Toronto).',
      ]);
      expect(RideEventLink.fromJson({'event': {'id': 'x'}}), isNull);
    });
  });

  group('the desk', () {
    test('conversations and one conversation', () {
      final t = ChatThreadSummary.listFrom([
        {
          'id': 't1',
          'with_desk': true,
          'waiting_since': '2026-12-06T20:00:00Z',
          'last_message_at': '2026-12-06T20:05:00Z',
          'customer_name': 'Avery Lane',
          'customer_email': 'customer@example.test',
          'last': line(1, 'customer', 'Hello'),
        },
        {'id': 't2', 'with_desk': false, 'last_message_at': '2026-12-06T20:05:00Z', 'customer_email': 'b@example.test'},
        {'id': 't3', 'last_message_at': '2026-12-06T20:05:00Z'},
      ]);
      expect(t.length, 2);
      expect(t[0].waiting, isTrue);
      expect(t[0].who, 'Avery Lane');
      expect(t[0].last!.body, 'Hello');
      expect(t[1].waiting, isFalse);
      expect(t[1].who, 'b@example.test');
      expect(ChatThreadSummary(id: 'x', withDesk: true, lastMessageAt: _epoch).who, 'A customer');
      final c = DeskChat.fromJson({'id': 't1', 'with_desk': true, 'messages': [line(2, 'desk', 'b'), line(1, 'customer', 'a')]})!;
      expect([for (final m in c.messages) m.body], ['a', 'b']);
      expect(c.who, 'A customer');
      expect(DeskChat.fromJson({'id': 't1'}), isNull);
    });

    test('the event form: the same checks and sentences as the database', () {
      final place = Place('The Warehouse', '132 Queens Quay E, Toronto', 43.644, -79.3667);
      final s = DateTime.utc(2026, 12, 9, 3);
      String? p({String title = 'Winter Warehouse Night', String v = 'The Warehouse', Place? pl, DateTime? st,
              DateTime? en, String? url, bool noPlace = false, bool noStart = false}) =>
          eventProblem(title: title, venue: v, place: noPlace ? null : (pl ?? place), startsAt: noStart ? null : (st ?? s),
              endsAt: en ?? s.add(const Duration(hours: 5)), url: url);
      expect(p(), isNull);
      expect(p(title: 'No'), 'Give the event a title (3 to 120 characters).');
      expect(p(title: 'x' * 121), 'Give the event a title (3 to 120 characters).');
      expect(p(title: 'x' * 120), isNull);
      expect(p(v: 'X'), 'Name the venue (2 to 120 characters).');
      expect(p(v: 'x' * 121), 'Name the venue (2 to 120 characters).');
      expect(p(noPlace: true), 'Choose where the event is.');
      expect(p(noStart: true), 'Set when it starts and ends.');
      expect(p(en: s), 'It ends after it starts, within 3 days.');
      expect(p(en: s.add(const Duration(days: 3, minutes: 1))), 'It ends after it starts, within 3 days.');
      expect(p(en: s.add(const Duration(days: 3))), isNull);
      expect(p(url: 'http://example.com'), 'The link starts with https:// (or leave it empty).');
      expect(p(url: 'https://a b'), 'The link starts with https:// (or leave it empty).');
      expect(p(url: 'https://${'x' * 301}'), 'The link starts with https:// (or leave it empty).');
      expect(p(url: 'https://${'x' * 300}'), isNull);
      expect(p(url: '  '), isNull);
      final j = eventSaveJson(title: ' Night ', venue: 'The Warehouse', place: place, startsAt: s,
          endsAt: s.add(const Duration(hours: 5)), url: ' ');
      expect(j, {
        'title': 'Night',
        'venue': 'The Warehouse',
        'place': place.toJson(),
        'starts_at': '2026-12-09T03:00:00.000Z',
        'ends_at': '2026-12-09T08:00:00.000Z',
        'url': null,
        'active': true,
      });
      expect(eventSaveJson(id: 'e1', title: 'Night', venue: 'V', place: place, startsAt: s, endsAt: s, active: false)['id'],
          'e1');

      final sql = File('../../supabase/migrations/20261211100000_chat_events.sql').readAsStringSync();
      for (final sentence in [
        'Give the event a title (3 to 120 characters).',
        'Name the venue (2 to 120 characters).',
        'Choose where the event is.',
        'Set when it starts and ends.',
        'It ends after it starts, within 3 days.',
        'The link starts with https:// (or leave it empty).',
      ]) {
        expect(sql.contains(sentence), isTrue, reason: sentence);
      }
      expect(sql.contains("k not in ('id', 'title', 'venue', 'place', 'starts_at', 'ends_at', 'url', 'active')"), isTrue);
      expect(sql.contains('length(v_url) > 308'), isTrue);
      expect(sql.contains('not between 1 and $chatMaxLength then'), isTrue);
      expect(sql.contains("interval '12 hours' and e.ends_at + interval '12 hours'"), isTrue);
      expect(sql.contains("when 'stays' then\n      if p ? 'listing_kind' then\n        if p ->> 'listing_kind' not in "
          "(${[for (final k in ListingKind.values) "'${k.db}'"].join(', ')})"), isTrue);
    });
  });
}

final _epoch = DateTime.utc(2026);
