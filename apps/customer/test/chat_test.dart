import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_customer/app.dart';
import 'package:concierge_customer/screens/ride_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> openChat(WidgetTester t, {void Function(FakeApi)? setUp}) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final api = FakeApi(userId: 'cust-1');
  setUp?.call(api);
  await t.pumpWidget(CustomerApp(api: api, refreshEvery: null));
  await t.pumpAndSettle();
  await t.tap(find.byIcon(Icons.chat_bubble_outline));
  await t.pumpAndSettle();
  return api;
}

Future<void> send(WidgetTester t, String text) async {
  await t.enterText(find.byKey(const Key('chat-input')), text);
  await t.tap(find.byKey(const Key('chat-send')));
  await t.pumpAndSettle();
}

/// Brings a widget on screen in a lazily built list without pulling the page down.
Future<void> reveal(WidgetTester t, Finder f) async {
  final list = find.byType(Scrollable).first;
  for (final step in [300.0, -300.0]) {
    for (var i = 0; i < 30 && f.evaluate().isEmpty; i++) {
      final p = t.state<ScrollableState>(list).position;
      if ((step < 0 && p.pixels <= p.minScrollExtent) || (step > 0 && p.pixels >= p.maxScrollExtent)) break;
      p.jumpTo((p.pixels + step).clamp(p.minScrollExtent, p.maxScrollExtent));
      await t.pump();
    }
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
}

Future<void> tapKey(WidgetTester t, String key) async {
  await reveal(t, find.byKey(Key(key)));
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

String _sendKey(FakeApi api, int i) => [for (final c in api.calls) if (c.startsWith('sendChat ')) c.split(' ')[1]][i];

void main() {
  final soon = DateTime.now().toUtc().add(const Duration(hours: 4));

  testWidgets('a first message: the concierge answers with a ride to an event, checked and booked by the customer',
      (t) async {
    final api = await openChat(t, setUp: (api) {
      api.eventRows.add(fakeEventRow(startsAt: soon));
      api.details['ride-1'] = fakeDetail();
      api.conciergeAnswers = (q) => (
            reply: 'I have prepared a Black SUV to the Warehouse. Open it to check the price and book.',
            suggestion: {
              'kind': 'ride',
              'event_id': 'event-1',
              'dropoff': {'label': 'The Warehouse', 'address': '132 Queens Quay E, Toronto', 'lat': 43.644, 'lng': -79.3667},
              'category': 'black_suv',
              'passengers': 2,
            },
          );
    });
    expect(find.byKey(const Key('chat-empty')), findsOneWidget);
    expect(find.text('The concierge answers; ask for a person any time.'), findsOneWidget);
    expect(find.textContaining('The concierge is an AI.'), findsOneWidget);

    await send(t, '  A car to the Warehouse tonight, for two.  ');
    expect(api.calls.where((c) => c.startsWith('sendChat ') || c == 'askConcierge').toList(),
        ['sendChat ${_sendKey(api, 0)} A car to the Warehouse tonight, for two.', 'askConcierge']);
    expect(find.text('A car to the Warehouse tonight, for two.'), findsOneWidget);
    expect(find.text('I have prepared a Black SUV to the Warehouse. Open it to check the price and book.'), findsOneWidget);
    expect(find.text('Concierge'), findsWidgets);
    expect(find.byKey(const Key('chat-empty')), findsNothing);
    final input = t.widget<TextField>(find.byKey(const Key('chat-input')));
    expect(input.controller!.text, '', reason: 'sent, so cleared');

    await t.tap(find.text('Open the ride to the event'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('prefilled-note')), findsOneWidget);
    expect(find.textContaining('linked to the event once it is booked'), findsOneWidget);
    expect(find.text('The Warehouse'), findsOneWidget, reason: 'the destination is filled in');
    expect(api.calls.where((c) => c.startsWith('book ')), isEmpty, reason: 'nothing is booked by the concierge');

    // The customer chooses where from and when, sees the price, and books it themselves.
    await tapKey(t, 'pickup');
    await t.enterText(find.byKey(const Key('place-search')), 'Yorkville Avenue');
    await t.pumpAndSettle();
    await t.tap(find.descendant(of: find.byType(ListTile), matching: find.text('Yorkville Avenue')).first);
    await t.pumpAndSettle();
    api.calls.clear();
    await tapKey(t, 'see-price');
    expect(find.textContaining('Choose a date and time'), findsWidgets, reason: 'the reservation needs a time first');
    expect(api.calls.where((c) => c.startsWith('book ')), isEmpty);
  });

  testWidgets('a prepared ride with its time is booked, then linked to the event', (t) async {
    final at = DateTime.now().toUtc().add(const Duration(hours: 3));
    final api = await openChat(t, setUp: (api) {
      api.eventRows.add(fakeEventRow(startsAt: soon));
      api.details['ride-1'] = fakeDetail();
      api.conciergeAnswers = (q) => (
            reply: 'Prepared.',
            suggestion: {
              'kind': 'ride',
              'event_id': 'event-1',
              'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave, Toronto, ON', 'lat': 43.6708, 'lng': -79.3935},
              'dropoff': {'label': 'The Warehouse', 'address': '132 Queens Quay E, Toronto', 'lat': 43.644, 'lng': -79.3667},
              'pickup_at': at.toIso8601String(),
            },
          );
    });
    await send(t, 'Book me to the Warehouse');
    await t.tap(find.text('Open the ride to the event'));
    await t.pumpAndSettle();
    expect(find.text(TorontoTime.format(at)), findsOneWidget);
    await tapKey(t, 'see-price');
    await tapKey(t, 'book');
    final booked = api.calls.indexWhere((c) => c.startsWith('book '));
    expect(booked, greaterThanOrEqualTo(0));
    expect(api.calls.indexOf('linkRideEvent ride-1 event-1'), greaterThan(booked), reason: 'linked after booking');
    expect(find.text('Your ride'), findsOneWidget);
    await reveal(t, find.byKey(const Key('event-title')));
    expect(find.text('Winter Warehouse Night'), findsOneWidget);
  });

  testWidgets('an event taken down before booking: the ride is still booked, not linked', (t) async {
    final at = DateTime.now().toUtc().add(const Duration(hours: 3));
    final api = await openChat(t, setUp: (api) {
      api.eventRows.add(fakeEventRow(startsAt: soon));
      api.details['ride-1'] = fakeDetail();
      api.conciergeAnswers = (q) => (
            reply: 'Prepared.',
            suggestion: {
              'kind': 'ride',
              'event_id': 'event-1',
              'pickup': {'label': 'Yorkville Avenue', 'address': '100 Yorkville Ave, Toronto, ON', 'lat': 43.6708, 'lng': -79.3935},
              'dropoff': {'label': 'The Warehouse', 'address': '132 Queens Quay E, Toronto', 'lat': 43.644, 'lng': -79.3667},
              'pickup_at': at.toIso8601String(),
            },
          );
    });
    await send(t, 'Book me to the Warehouse');
    await t.tap(find.text('Open the ride to the event'));
    await t.pumpAndSettle();
    api.eventRows.first['active'] = false;
    await tapKey(t, 'see-price');
    await tapKey(t, 'book');
    expect(api.calls, contains('linkRideEvent ride-1 event-1'));
    expect(api.rideEventRows, isEmpty);
    expect(find.text('Your ride'), findsOneWidget, reason: 'the booking stands');
  });

  testWidgets('without the concierge set up, the conversation goes to a person and stays there', (t) async {
    final api = await openChat(t);
    await send(t, 'Hello?');
    expect(find.text('The concierge could not answer just now, so a person at the desk answers here.'), findsOneWidget);
    expect(find.text('A person at the desk answers here.'), findsOneWidget);
    expect(find.byKey(const Key('ask-person')), findsNothing);
    expect(find.textContaining('The concierge is an AI.'), findsNothing);
    api.calls.clear();
    await send(t, 'Still there?');
    expect(api.calls.contains('askConcierge'), isFalse, reason: 'the desk has it');
    expect(find.byKey(const Key('ask-again')), findsNothing);
  });

  testWidgets('asking for a person', (t) async {
    final api = await openChat(t);
    await t.tap(find.byKey(const Key('ask-person')));
    await t.pumpAndSettle();
    expect(api.calls, contains('askForPerson'));
    expect(find.text('You asked for a person. Someone at the desk answers here.'), findsOneWidget);
    expect(find.text('A person at the desk answers here.'), findsOneWidget);
    expect(find.byKey(const Key('ask-person')), findsNothing);
  });

  testWidgets('a failed send keeps the text and its key; a changed text gets a new key', (t) async {
    final api = await openChat(t);
    api.nextError = const ApiException('Could not send the message. Check your connection and try again.');
    await send(t, 'A car at nine');
    expect(find.byKey(const Key('chat-error')), findsOneWidget);
    expect(t.widget<TextField>(find.byKey(const Key('chat-input'))).controller!.text, 'A car at nine');
    await t.tap(find.byKey(const Key('chat-send')));
    await t.pumpAndSettle();
    expect(_sendKey(api, 1), _sendKey(api, 0), reason: 'a retry of the same message is the same message');
    expect(find.byKey(const Key('chat-error')), findsNothing);
    await send(t, 'A car at ten');
    expect(_sendKey(api, 2), isNot(_sendKey(api, 0)));
  });

  testWidgets('the same words sent again are a new message; an empty message is not sent', (t) async {
    final api = await openChat(t, setUp: (api) => api.conciergeAnswers = (q) => (reply: 'Noted.', suggestion: null));
    await send(t, 'Thanks');
    await send(t, 'Thanks');
    expect([for (final r in api.chatRows) if (r['sender'] == 'customer') r['body']], ['Thanks', 'Thanks']);
    expect(_sendKey(api, 1), isNot(_sendKey(api, 0)));
    expect(t.widget<TextField>(find.byKey(const Key('chat-input'))).controller!.text, isEmpty);
    api.calls.clear();
    await send(t, '   ');
    expect(api.calls.where((c) => c.startsWith('sendChat')), isEmpty);
  });

  testWidgets('a person at the desk is named; opening the tab shows what came in meanwhile', (t) async {
    Map<String, Object?> desk(int seq, String body) => {'id': 'd$seq', 'seq': 1000 + seq, 'sender': 'desk',
        'body': body, 'author': 'Morgan', 'created_at': '2026-12-06T21:00:00Z'};
    final api = await openChat(t, setUp: (api) {
      api.chatWithDesk = true;
      api.chatRows.add(desk(1, 'Morgan here. How can I help?'));
    });
    expect(find.text('Morgan at the desk'), findsOneWidget);
    expect(find.text('You'), findsNothing, reason: 'your own lines are not labelled');
    await t.tap(find.byIcon(Icons.person_outline));
    await t.pumpAndSettle();
    api.chatRows.add(desk(2, 'Your car is confirmed.'));
    await t.tap(find.byIcon(Icons.chat_bubble_outline));
    await t.pumpAndSettle();
    expect(find.text('Your car is confirmed.'), findsOneWidget);
  });

  testWidgets('a refusal is shown as the database says it', (t) async {
    final api = await openChat(t);
    api.nextError = const ApiException('You have sent a lot of messages. Wait a few minutes, or call the desk.');
    await send(t, 'Hello');
    expect(find.text('You have sent a lot of messages. Wait a few minutes, or call the desk.'), findsOneWidget);
    expect(api.calls.contains('askConcierge'), isFalse);
  });

  testWidgets('when the concierge cannot be reached, the customer can ask again', (t) async {
    final api = await openChat(t, setUp: (api) => api.conciergeAnswers = (q) => (reply: 'Here I am.', suggestion: null));
    api.askConciergeError = const ApiException('Could not reach the concierge. Check your connection and try again.');
    await send(t, 'Hello');
    expect(find.text('The concierge could not answer just now. Try again, or ask for a person.'), findsOneWidget);
    expect(find.text('Here I am.'), findsNothing);
    await t.tap(find.byKey(const Key('ask-again')));
    await t.pumpAndSettle();
    expect(find.text('Here I am.'), findsOneWidget);
    expect(find.byKey(const Key('ask-again')), findsNothing);
  });

  testWidgets('other suggestions open the right screen', (t) async {
    var next = <String, Object?>{'kind': 'stays', 'listing_kind': 'yacht'};
    final api = await openChat(t, setUp: (api) => api.conciergeAnswers = (q) => (reply: 'Have a look.', suggestion: next));
    await send(t, 'A yacht for Saturday?');
    await t.tap(find.text('See yacht charters'));
    await t.pumpAndSettle();
    expect(api.calls, contains('browseStays yacht'));
    expect(find.byKey(const Key('kind-yacht')), findsOneWidget);

    await t.tap(find.byIcon(Icons.chat_bubble_outline));
    await t.pumpAndSettle();
    next = {'kind': 'travel', 'travel_kind': 'flight'};
    await send(t, 'And a flight to Paris');
    await t.tap(find.text('Ask for a flight'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('t-origin')), findsOneWidget, reason: 'the flight form');
    await t.pageBack();
    await t.pumpAndSettle();

    next = {'kind': 'journey'};
    await send(t, 'A wedding in June');
    await t.tap(find.text('Ask for a quote'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('j-pickup')), findsOneWidget, reason: 'the bespoke journey form');
  });

  testWidgets('earlier messages come on request', (t) async {
    final api = await openChat(t, setUp: (api) {
      for (var i = 1; i <= 55; i++) {
        api.chatRows.add({'id': 'old-$i', 'seq': i, 'sender': 'customer', 'body': 'Line $i',
            'created_at': '2026-12-01T10:00:00Z'});
      }
    });
    expect(find.text('Line 55'), findsOneWidget);
    await reveal(t, find.byKey(const Key('older')));
    await t.tap(find.byKey(const Key('older')));
    await t.pumpAndSettle();
    expect(api.calls.last, 'myChat 6');
    await reveal(t, find.text('Line 1'));
    expect(find.text('Line 1'), findsOneWidget);
    expect(find.byKey(const Key('older')), findsNothing);
  });

  group('a ride for an event', () {
    Future<FakeApi> openRide(WidgetTester t, {void Function(FakeApi)? setUp}) async {
      final api = FakeApi(userId: 'c')..details['ride-1'] = fakeDetail();
      setUp?.call(api);
      t.view.physicalSize = const Size(1170, 2532);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(ApiScope(api: api, child: MaterialApp(home: const RideScreen(rideId: 'ride-1'))));
      await t.pumpAndSettle();
      return api;
    }

    testWidgets('linking offers only the events around the ride', (t) async {
      final api = await openRide(t, setUp: (api) {
        api.eventRows.addAll([
          fakeEventRow(startsAt: soon),
          fakeEventRow(id: 'event-2', title: 'Next Week Night', startsAt: soon.add(const Duration(days: 7))),
          fakeEventRow(id: 'event-3', title: 'Taken Down', startsAt: soon, active: false),
        ]);
      });
      await tapKey(t, 'link-event');
      expect(find.byKey(const Key('pick-event-event-1')), findsOneWidget);
      expect(find.text('Next Week Night'), findsNothing);
      expect(find.text('Taken Down'), findsNothing);
      await t.tap(find.byKey(const Key('pick-event-event-1')));
      await t.pumpAndSettle();
      expect(api.calls, contains('linkRideEvent ride-1 event-1'));
      await reveal(t, find.byKey(const Key('event-title')));
      expect(find.text('Winter Warehouse Night'), findsOneWidget);
      await tapKey(t, 'unlink-event');
      expect(api.calls, contains('unlinkRideEvent ride-1'));
      await reveal(t, find.byKey(const Key('link-event')));
      expect(find.byKey(const Key('event-title')), findsNothing);
    });

    testWidgets('no event around the ride: said, nothing linked', (t) async {
      final api = await openRide(t, setUp: (api) =>
          api.eventRows.add(fakeEventRow(startsAt: soon.add(const Duration(days: 3)))));
      await tapKey(t, 'link-event');
      expect(find.text('No BottlesUp event is listed around the time of this ride.'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('linkRideEvent')), isEmpty);
    });

    testWidgets('a changed event is shown for review; keeping the ride clears it', (t) async {
      final api = await openRide(t, setUp: (api) {
        final row = fakeEventRow(startsAt: soon);
        api.rideEventRows['ride-1'] = {
          'event': row,
          'needs_review': true,
          'was_starts_at': soon.subtract(const Duration(hours: 1)).toIso8601String(),
          'was_address': '220 King St W, Toronto',
          'taken_down': false,
        };
      });
      await reveal(t, find.byKey(const Key('event-review')));
      expect(find.textContaining('The event now starts ${TorontoTime.format(soon)}'), findsOneWidget);
      expect(find.text('The event has moved to 132 Queens Quay E, Toronto (it was at 220 King St W, Toronto).'),
          findsOneWidget);
      await tapKey(t, 'keep-ride-event');
      expect(api.calls, contains('keepRideForEvent ride-1'));
      expect(find.byKey(const Key('event-review')), findsNothing);
      expect(find.byKey(const Key('keep-ride-event')), findsNothing);
    });

    testWidgets('an ended ride with no event says so and offers nothing', (t) async {
      await openRide(t, setUp: (api) => api.details['ride-1'] = fakeDetail(status: RideStatus.completed));
      await reveal(t, find.text('Not linked to an event.'));
      expect(find.byKey(const Key('link-event')), findsNothing);
    });

    testWidgets('a failure to read the event is said', (t) async {
      await openRide(t, setUp: (api) =>
          api.rideEventError = const ApiException('Could not load the event. Check your connection and try again.'));
      await reveal(t, find.byKey(const Key('event-error')));
      expect(find.text('Could not load the event. Check your connection and try again.'), findsOneWidget);
    });

    testWidgets('an ended ride shows its event but cannot change it', (t) async {
      await openRide(t, setUp: (api) {
        api.details['ride-1'] = fakeDetail(status: RideStatus.completed);
        api.rideEventRows['ride-1'] = {'event': fakeEventRow(startsAt: soon), 'needs_review': false};
      });
      await reveal(t, find.byKey(const Key('event-title')));
      expect(find.byKey(const Key('unlink-event')), findsNothing);
      expect(find.byKey(const Key('link-event')), findsNothing);
    });

    testWidgets('on a server without events, the section is not shown', (t) async {
      final api = await openRide(t, setUp: (api) => api.eventsSetUp = false);
      expect(api.calls, contains('rideEvent ride-1'), reason: 'it asked');
      expect(find.text('BottlesUp event'), findsNothing, reason: 'Eyebrow uppercases');
      expect(find.text('BOTTLESUP EVENT'), findsNothing);
    });
  });
}
