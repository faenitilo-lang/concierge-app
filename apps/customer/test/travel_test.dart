import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_customer/screens/travel_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime.utc(2026, 12, 5, 20);

/// Days and times the pickers answer, in order; null once they run out (the person went back).
final days = <DateTime>[];
final clocks = <({int hour, int minute})>[];
final asked = <String>[];

Future<void> open(WidgetTester t, FakeApi api) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  days.clear();
  clocks.clear();
  asked.clear();
  await t.pumpWidget(ApiScope(
    api: api,
    child: MaterialApp(
      key: UniqueKey(),
      home: TravelScreen(
        now: () => now,
        pickDay: (_, title, first, last) async {
          asked.add('$title ${dayIso(first)} ${dayIso(last)}');
          return days.isEmpty ? null : days.removeAt(0);
        },
        pickClock: (_, title) async => clocks.isEmpty ? null : clocks.removeAt(0),
      ),
    ),
  ));
  await t.pumpAndSettle();
}

/// Brings a widget on screen without pulling the page down.
Future<void> reveal(WidgetTester t, Finder f) async {
  final list = find.byType(Scrollable).last;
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

Future<void> typeIn(WidgetTester t, String key, String text) async {
  await reveal(t, find.byKey(Key(key)));
  await t.enterText(find.byKey(Key(key)), text);
  await t.pumpAndSettle();
}

Future<void> choose(WidgetTester t, String key, String item) async {
  await tapKey(t, key);
  await t.tap(find.text(item).last);
  await t.pumpAndSettle();
}

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

String button(WidgetTester t, String key) =>
    ((t.widget(find.byKey(Key(key))) as FilledButton).child as Text).data!;

FakeApi places() => FakeApi(userId: 'c')
  ..browseRows.addAll([
    fakeListingRow(),
    fakeListingRow(id: 'listing-2', kind: 'yacht', title: 'Harbour cruiser', area: 'Toronto Harbour', price: 60000,
        fee: 30000, maxGuests: 10),
  ]);

void main() {
  group('the tab', () {
    testWidgets('places to stay, filtered by kind; nothing of a kind is said', (t) async {
      final api = places();
      await open(t, api);
      expect(api.calls, containsAll(['browseStays null', 'myStays', 'myTravel']));
      expect(find.text('Lakeside villa'), findsOneWidget);
      expect(find.text('Villa · Muskoka, Ontario · Vale Villas'), findsOneWidget);
      expect(find.text('Up to 8 guests · 4 bedrooms · 2 nights or more'), findsOneWidget);
      expect(text(t, 'place-price-listing-1'), 'CA\$800.00 a night');
      expect(text(t, 'place-price-listing-2'), 'CA\$600.00 an hour');
      expect(find.text('YOUR TRAVEL'), findsNothing);
      await tapKey(t, 'kind-yacht');
      expect(api.calls.last, 'myTravel');
      expect(api.calls, contains('browseStays yacht'));
      expect(find.text('Lakeside villa'), findsNothing);
      expect(find.text('Harbour cruiser'), findsOneWidget);
      await tapKey(t, 'kind-residence');
      expect(find.byKey(const Key('no-places')), findsOneWidget);
      await tapKey(t, 'kind-all');
      expect(find.text('Lakeside villa'), findsOneWidget);
    });

    testWidgets('the customer\'s stays and requests, with where each stands', (t) async {
      final api = places()
        ..stayRows.addAll([
          fakeStayRow(id: 'a', status: 'accepted'),
          fakeStayRow(id: 'b', status: 'declined', declineReason: 'Closed that week.'),
          fakeStayRow(id: 'c', status: 'cancelled', cancelledBy: 'host', cancelReason: 'A burst pipe.'),
        ])
        ..travelRows.addAll([
          fakeTravelRow(status: 'quoted', quotes: [fakeTravelQuoteRow()]),
          fakeTravelRow(id: 'travel-2', kind: 'hotel', status: 'booked', reference: 'HX-2231'),
          fakeTravelRow(id: 'travel-3', status: 'closed', closedNote: 'No seats that week.'),
        ]);
      await open(t, api);
      expect(text(t, 'my-stay-status-a'), 'Confirmed');
      expect(text(t, 'my-stay-status-b'), 'Declined: Closed that week.');
      expect(text(t, 'my-stay-status-c'), 'Cancelled by the host: A burst pipe.');
      expect(find.text('Toronto Pearson to London Heathrow'), findsNWidgets(2));
      expect(text(t, 'my-travel-status-travel-1'), 'Options to choose from');
      await reveal(t, find.byKey(const Key('my-travel-status-travel-2')));
      expect(text(t, 'my-travel-status-travel-2'), 'Booked · reference HX-2231');
      expect(find.text('Hotel in Paris'), findsOneWidget);
      await reveal(t, find.byKey(const Key('my-travel-status-travel-3')));
      expect(text(t, 'my-travel-status-travel-3'), 'Not available: No seats that week.');
    });

    testWidgets('could not load: said, and tried again', (t) async {
      final api = places()..nextError = const ApiException('Could not load. Try again.');
      await open(t, api);
      expect(find.text('Could not load. Try again.'), findsOneWidget);
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(find.text('Lakeside villa'), findsOneWidget);
    });
  });

  group('a villa', () {
    testWidgets('choose the nights, see the price with tax, ask once with the total seen', (t) async {
      final api = places();
      await open(t, api);
      await tapKey(t, 'place-listing-1');
      expect(api.calls.last, 'stayListing listing-1');
      expect(text(t, 'place-terms'), 'Free to cancel until 7 days before it starts; after that 50% of the total is kept.');
      expect(find.text('Cleaning: CA\$250.00 once'), findsOneWidget);
      expect(button(t, 'ask-host'), 'Choose your dates');
      expect((t.widget(find.byKey(const Key('ask-host'))) as FilledButton).onPressed, isNull);
      days.add(DateTime(2026, 12, 18));
      await tapKey(t, 'check-in');
      expect(asked.last, 'The day you arrive 2026-12-06 2027-12-05');
      expect(find.text('Fri, Dec 18'), findsOneWidget);
      expect(find.text('Sun, Dec 20'), findsOneWidget, reason: 'leaving after the shortest stay');
      expect(api.calls.last, 'quoteStay listing-1 check_in=2026-12-18 check_out=2026-12-20 guests=2');
      days.add(DateTime(2026, 12, 21));
      await tapKey(t, 'check-out');
      expect(asked.last, 'The day you leave 2026-12-19 2027-01-15');
      expect(api.calls.last, 'quoteStay listing-1 check_in=2026-12-18 check_out=2026-12-21 guests=2');
      await reveal(t, find.byKey(const Key('stay-total')));
      expect(find.text('3 nights × CA\$800.00'), findsOneWidget);
      expect(find.text('HST 13%'), findsOneWidget);
      expect(text(t, 'stay-total'), 'CA\$2,994.50');
      await typeIn(t, 'stay-note', ' Arriving late. ');
      expect(button(t, 'ask-host'), 'Ask the host · CA\$2,994.50');
      await tapKey(t, 'ask-host');
      final sent = api.calls.where((c) => c.startsWith('requestStay')).toList();
      expect(sent.single, matches(RegExp(r'^requestStay listing-1 \S+ 299450 Arriving late\.$')));
      expect(text(t, 'travel-notice'), 'Sent. The host answers in a day at most; you see it here.');
      expect(text(t, 'my-stay-status-stay-1'), 'Waiting for the host');
    });

    testWidgets('too few nights, or taken: said in the database\'s words, and nothing can be asked', (t) async {
      final api = FakeApi(userId: 'c')
        ..browseRows.add(fakeListingRow(takenDays: [{'first_day': '2026-12-24', 'last_day': '2026-12-26'}]));
      await open(t, api);
      await tapKey(t, 'place-listing-1');
      expect(find.text('NOT AVAILABLE'), findsOneWidget);
      expect(find.text('Thu, Dec 24 to Sat, Dec 26'), findsOneWidget);
      days.addAll([DateTime(2026, 12, 18), DateTime(2026, 12, 19)]);
      await tapKey(t, 'check-in');
      await tapKey(t, 'check-out');
      expect(text(t, 'stay-error'), 'This place needs at least 2 nights.');
      expect((t.widget(find.byKey(const Key('ask-host'))) as FilledButton).onPressed, isNull);
      days.add(DateTime(2026, 12, 25));
      await tapKey(t, 'check-out');
      expect(text(t, 'stay-error'), 'Those dates are not available. Choose others.');
      days.add(DateTime(2026, 12, 21));
      await tapKey(t, 'check-out');
      expect(find.byKey(const Key('stay-error')), findsNothing);
      expect(button(t, 'ask-host'), 'Ask the host · CA\$2,994.50');
    });

    testWidgets('a retry is the same request; new dates or a new price are a new one', (t) async {
      final api = places();
      await open(t, api);
      await tapKey(t, 'place-listing-1');
      days.addAll([DateTime(2026, 12, 18), DateTime(2026, 12, 21)]);
      await tapKey(t, 'check-in');
      await tapKey(t, 'check-out');
      api.nextError = const ApiException('Could not send the request. Check your connection and try again.');
      await tapKey(t, 'ask-host');
      expect(text(t, 'stay-error'), 'Could not send the request. Check your connection and try again.');
      api.nextError = const ApiException('Could not send the request. Check your connection and try again.');
      await tapKey(t, 'ask-host');
      String keyOf(String c) => c.split(' ')[2];
      final sent = [for (final c in api.calls.where((c) => c.startsWith('requestStay'))) keyOf(c)];
      expect(sent[0], sent[1], reason: 'a retry is the same request');
      await choose(t, 'guests', '3 guests');
      expect(api.calls.last, 'quoteStay listing-1 check_in=2026-12-18 check_out=2026-12-21 guests=3');
      api.browseRows[0] = fakeListingRow(price: 90000);
      await tapKey(t, 'ask-host');
      expect(keyOf(api.calls.lastWhere((c) => c.startsWith('requestStay'))), isNot(sent[0]),
          reason: 'other guests are another request');
      expect(text(t, 'stay-error'), 'The price is now CA\$3,333.50. Check it and try again.');
      expect(text(t, 'stay-total'), 'CA\$3,333.50');
      final before = keyOf(api.calls.lastWhere((c) => c.startsWith('requestStay')));
      await tapKey(t, 'ask-host');
      final last = api.calls.lastWhere((c) => c.startsWith('requestStay'));
      expect(last.split(' ')[3], '333350');
      expect(keyOf(last), isNot(before), reason: 'a new price is a new request');
      expect(text(t, 'travel-notice'), 'Sent. The host answers in a day at most; you see it here.');
    });
  });

  group('a yacht', () {
    testWidgets('a start time and hours, priced by the hour', (t) async {
      final api = places();
      await open(t, api);
      await tapKey(t, 'place-listing-2');
      expect(button(t, 'ask-host'), 'Choose when it starts');
      expect(find.byKey(const Key('check-in')), findsNothing);
      days.add(DateTime(2026, 12, 12));
      clocks.add((hour: 14, minute: 0));
      await tapKey(t, 'starts-at');
      expect(asked.last, 'The day of the charter 2026-12-05 2027-12-05');
      expect(find.text('Sat, Dec 12 · 2:00 PM ET'), findsOneWidget);
      expect(api.calls.last, 'quoteStay listing-2 starts_at=2026-12-12T19:00:00.000Z hours=2 guests=2');
      await choose(t, 'hours', '4 hours');
      expect(api.calls.last, 'quoteStay listing-2 starts_at=2026-12-12T19:00:00.000Z hours=4 guests=2');
      await reveal(t, find.byKey(const Key('stay-total')));
      expect(find.text('4 hours × CA\$600.00'), findsOneWidget);
      expect(find.text('Crew and fuel'), findsOneWidget);
      expect(text(t, 'stay-total'), 'CA\$3,051.00');
      await tapKey(t, 'ask-host');
      expect(api.calls.lastWhere((c) => c.startsWith('requestStay')), matches(RegExp(r'^requestStay listing-2 \S+ 305100$')));
    });

    testWidgets('going back from the time picker changes nothing', (t) async {
      final api = places();
      await open(t, api);
      await tapKey(t, 'place-listing-2');
      days.add(DateTime(2026, 12, 12));
      await tapKey(t, 'starts-at');
      expect(api.calls.where((c) => c.startsWith('quoteStay')), isEmpty);
      expect(find.text('Choose a day and time'), findsOneWidget);
    });
  });

  group('a stay', () {
    testWidgets('cancelling late costs a fee: said first, sent with the fee seen, and said after', (t) async {
      final msg = 'Cancelling now costs CA\$1,497.25 (50% of the total): it is less than 7 days before it starts.';
      final api = places()
        ..stayRows.add(fakeStayRow(status: 'accepted', guest: 'Avery', cancelFee: 149725, cancelMessage: msg));
      await open(t, api);
      await tapKey(t, 'my-stay-stay-1');
      expect(text(t, 'stay-status'), 'Confirmed');
      expect(text(t, 'stay-address'), '12 Shore Road, Port Carling');
      expect(text(t, 'stay-cancel-message'), msg);
      await tapKey(t, 'cancel-stay');
      expect(find.text(msg), findsNWidgets(2));
      await t.tap(find.text('Keep it'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('cancelStay')), isEmpty);
      await tapKey(t, 'cancel-stay');
      expect(find.text('Cancel · CA\$1,497.25'), findsOneWidget);
      await t.tap(find.byKey(const Key('confirm-cancel-stay')));
      await t.pumpAndSettle();
      expect(api.calls, contains('cancelStay stay-1 149725'));
      expect(text(t, 'travel-notice'), 'Cancelled.');
      expect(text(t, 'my-stay-status-stay-1'), 'Cancelled · CA\$1,497.25 cancellation fee');
    });

    testWidgets('a fee that changed is refused and the new one is shown; a free cancel says so', (t) async {
      final api = places()..stayRows.add(fakeStayRow(status: 'accepted', guest: 'Avery'));
      await open(t, api);
      await tapKey(t, 'my-stay-stay-1');
      expect(find.text('Cancel'), findsOneWidget);
      api.stayRows[0]['cancel_fee_minor'] = 149725;
      await tapKey(t, 'cancel-stay');
      await t.tap(find.byKey(const Key('confirm-cancel-stay')));
      await t.pumpAndSettle();
      expect(api.calls, contains('cancelStay stay-1 0'));
      expect(text(t, 'stay-cancel-error'), 'The cancellation fee is now CA\$1,497.25. Check it and try again.');
      expect(find.text('Cancel · CA\$1,497.25 fee'), findsOneWidget);
    });

    testWidgets('once it has started it cannot be cancelled here, and that is said', (t) async {
      final api = places()
        ..stayRows.add(fakeStayRow(status: 'accepted', canCancel: false, cancelMessage: 'It has started. Call the desk.'));
      await open(t, api);
      await tapKey(t, 'my-stay-stay-1');
      expect(text(t, 'stay-cancel-message'), 'It has started. Call the desk.');
      expect(find.byKey(const Key('cancel-stay')), findsNothing);
    });

    testWidgets('a request waiting for the host: the deadline, and no address yet', (t) async {
      final api = places()..stayRows.add(fakeStayRow());
      await open(t, api);
      await tapKey(t, 'my-stay-stay-1');
      expect(find.text('The host answers by Sun, Dec 6 · 3:00 PM ET.'), findsOneWidget);
      expect(find.byKey(const Key('stay-address')), findsNothing);
      expect(find.text('Arrive from 3 PM, leave by 11 AM.'), findsOneWidget);
    });
  });

  group('hotels and flights', () {
    testWidgets('a flight: checked in the database\'s words, sent with only its fields, listed', (t) async {
      final api = places();
      await open(t, api);
      await tapKey(t, 'ask-flight');
      await tapKey(t, 't-send');
      expect(text(t, 't-error'), 'Say where you are going (2 to 120 characters).');
      await typeIn(t, 't-destination', 'London Heathrow');
      await tapKey(t, 't-send');
      expect(text(t, 't-error'), 'Say where you fly from (2 to 120 characters).');
      await typeIn(t, 't-origin', 'Toronto Pearson');
      await tapKey(t, 't-send');
      expect(text(t, 't-error'), 'Choose a date from tomorrow, up to a year ahead.');
      expect(api.calls.where((c) => c.startsWith('requestTravel')), isEmpty);
      days.addAll([DateTime(2027, 1, 4), DateTime(2027, 1, 11)]);
      await tapKey(t, 't-depart');
      expect(asked.last, 'The day you fly 2026-12-06 2027-12-06');
      await tapKey(t, 't-return');
      expect(find.text('Mon, Jan 11'), findsOneWidget);
      await tapKey(t, 'clear-t-return');
      expect(find.text('One way'), findsOneWidget);
      days.addAll([DateTime(2027, 1, 11), DateTime(2027, 1, 20)]);
      await tapKey(t, 't-return');
      await tapKey(t, 't-depart');
      expect(find.text('One way'), findsOneWidget, reason: 'a return before the new departure is dropped');
      days.add(DateTime(2027, 1, 4));
      await tapKey(t, 't-depart');
      await choose(t, 't-cabin', 'First');
      await typeIn(t, 't-budget', '9000');
      await typeIn(t, 't-notes', 'Aisle seats.');
      await tapKey(t, 't-send');
      expect(api.calls.lastWhere((c) => c.startsWith('requestTravel')),
          matches(RegExp(r'^requestTravel \S+ kind=flight destination=London Heathrow origin=Toronto Pearson '
              r'depart_on=2027-01-04 travellers=2 cabin=first budget_minor=900000 notes=Aisle seats\.$')));
      expect(text(t, 'travel-notice'), 'Sent to the desk. Its options come back here.');
      expect(text(t, 'my-travel-status-travel-1'), 'The desk is looking');
    });

    testWidgets('a hotel needs the day you leave; a retry keeps its key, a change gets a new one', (t) async {
      final api = places();
      await open(t, api);
      await tapKey(t, 'ask-hotel');
      expect(find.byKey(const Key('t-origin')), findsNothing);
      expect(find.byKey(const Key('t-cabin')), findsNothing);
      await typeIn(t, 't-destination', 'Paris');
      days.add(DateTime(2027, 1, 4));
      await tapKey(t, 't-depart');
      await tapKey(t, 't-send');
      expect(text(t, 't-error'), 'Choose the day you leave: after the day you arrive, within 60 nights.');
      days.add(DateTime(2027, 1, 8));
      await tapKey(t, 't-return');
      expect(asked.last, 'The day you leave 2027-01-05 2027-03-05');
      api.nextError = const ApiException('Could not send. Try again.');
      await tapKey(t, 't-send');
      expect(text(t, 't-error'), 'Could not send. Try again.');
      await tapKey(t, 't-send');
      final keys = [for (final c in api.calls.where((c) => c.startsWith('requestTravel'))) c.split(' ')[1]];
      expect(keys[0], keys[1]);
      expect(api.calls.last, isNot(startsWith('requestTravel')));
      expect(text(t, 'my-travel-status-travel-1'), 'The desk is looking');
      expect(find.text('Hotel in Paris'), findsOneWidget);

      await tapKey(t, 'ask-hotel');
      await typeIn(t, 't-destination', 'Rome');
      days.addAll([DateTime(2027, 2, 1), DateTime(2027, 2, 3)]);
      await tapKey(t, 't-depart');
      await tapKey(t, 't-return');
      api.nextError = const ApiException('Could not send. Try again.');
      await tapKey(t, 't-send');
      await choose(t, 't-rooms', '2');
      await tapKey(t, 't-send');
      final more = [for (final c in api.calls.where((c) => c.startsWith('requestTravel'))) c.split(' ')[1]];
      expect(more[3], isNot(more[2]), reason: 'two rooms is another request');
      expect(api.calls.lastWhere((c) => c.startsWith('requestTravel')), contains('rooms=2'));
    });

    testWidgets('options: accepting asks first with the terms, is sent with the total seen, and is said', (t) async {
      final api = places()
        ..travelRows.add(fakeTravelRow(status: 'quoted', quotes: [
          fakeTravelQuoteRow(),
          fakeTravelQuoteRow(id: 'tq-2', supplier: 'Sample Airways',
              lines: [{'label': 'Two first class seats', 'amount_minor': 1500000}], terms: 'Refundable.'),
        ]));
      await open(t, api);
      await tapKey(t, 'my-travel-travel-1');
      expect(text(t, 'travel-status'), 'Options to choose from');
      expect(find.text('2 travellers · Business'), findsOneWidget);
      expect(text(t, 'quote-total-tq-1'), 'Total CA\$8,650.00');
      expect(text(t, 'quote-status-tq-1'), startsWith('Valid until '));
      await tapKey(t, 'accept-quote-tq-1');
      expect(find.textContaining('Changes for a fee of \$300 per person; no refunds.'), findsNWidgets(2));
      await t.tap(find.text('Back'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('acceptTravelQuote')), isEmpty);
      (api.travelRows[0]['quotes'] as List)[0] = fakeTravelQuoteRow(
          lines: [{'label': 'Two business class seats, taxes included', 'amount_minor': 900000}]);
      await tapKey(t, 'accept-quote-tq-1');
      await t.tap(find.byKey(const Key('confirm-accept-quote')));
      await t.pumpAndSettle();
      expect(text(t, 'travel-request-error'), 'This quote is CA\$9,000.00. Check it and accept again.');
      expect(text(t, 'quote-total-tq-1'), 'Total CA\$9,000.00', reason: 'read again');
      await tapKey(t, 'accept-quote-tq-1');
      await t.tap(find.byKey(const Key('confirm-accept-quote')));
      await t.pumpAndSettle();
      expect(api.calls, contains('acceptTravelQuote tq-1 900000'));
      expect(text(t, 'travel-request-notice'), 'Accepted. The desk books it and sends you the reference.');
      expect(text(t, 'travel-status'), 'Accepted: the desk is booking it');
      expect(find.byKey(const Key('quote-tq-2')), findsNothing);
      expect(find.byKey(const Key('cancel-travel')), findsNothing);
      expect(find.text('Being booked with the supplier: to change or cancel it, ask the desk.'), findsOneWidget);
    });

    testWidgets('cancelling a request asks first, and is said back on the tab', (t) async {
      final api = places()..travelRows.add(fakeTravelRow());
      await open(t, api);
      await tapKey(t, 'my-travel-travel-1');
      expect(find.text('The desk is looking. Its options appear here.'), findsOneWidget);
      await tapKey(t, 'cancel-travel');
      await t.tap(find.text('Keep it'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('cancelTravel')), isEmpty);
      await tapKey(t, 'cancel-travel');
      await t.tap(find.byKey(const Key('confirm-cancel-travel')));
      await t.pumpAndSettle();
      expect(api.calls, contains('cancelTravel travel-1'));
      expect(text(t, 'travel-notice'), 'Cancelled.');
      expect(text(t, 'my-travel-status-travel-1'), 'Cancelled');
    });
  });
}
