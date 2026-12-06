import 'package:concierge_admin/app.dart';
import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> open(WidgetTester t, FakeApi api) async {
  t.view.physicalSize = const Size(1400, 1100);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AdminApp(api: api, openUrl: (_) async {}));
  await t.pumpAndSettle();
  await t.tap(find.text('Travel'));
  await t.pumpAndSettle();
  return api;
}

FakeApi desk() => FakeApi(userId: 'a', role: 'admin');

Future<void> tapKey(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> typeIn(WidgetTester t, String key, String text) async {
  final f = find.byKey(Key(key));
  await t.ensureVisible(f);
  await t.enterText(f, text);
  await t.pumpAndSettle();
}

Future<void> answer(WidgetTester t, String text) async {
  await t.enterText(find.byKey(const Key('review-note')), text);
  await t.tap(find.byKey(const Key('confirm-note')));
  await t.pumpAndSettle();
}

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

String snack() =>
    (find.descendant(of: find.byType(SnackBar), matching: find.byType(Text)).evaluate().single.widget as Text).data!;

void main() {
  group('hotels and flights', () {
    testWidgets('the open ones by default: what, when, for whom and how it stands; All shows the rest', (t) async {
      final api = desk()
        ..deskTravelRows.addAll([
          fakeTravelRow(customer: 'Avery Lane'),
          fakeTravelRow(id: 'travel-2', kind: 'hotel', status: 'booked', reference: 'HX-2231', customer: 'Jamie Cole'),
        ]);
      await open(t, api);
      expect(api.calls, containsAll(['adminTravel true', 'adminStays true', 'adminListings']));
      expect(find.text('Flight: Toronto Pearson to London Heathrow'), findsOneWidget);
      expect(find.textContaining('2 travellers · Business'), findsOneWidget);
      expect(find.text('For Avery Lane · avery@example.com'), findsOneWidget);
      expect(find.text('Notes: Aisle seats.'), findsOneWidget);
      expect(text(t, 'travel-status-travel-1'), 'New: no option sent yet');
      expect(find.byKey(const Key('travel-travel-2')), findsNothing);
      expect(find.byKey(const Key('booked-travel-travel-1')), findsNothing);
      await tapKey(t, 'travel-all');
      expect(api.calls, contains('adminTravel false'));
      expect(text(t, 'travel-status-travel-2'), 'Booked · reference HX-2231');
      expect(find.byKey(const Key('quote-travel-travel-2')), findsNothing);
      expect(find.byKey(const Key('cancel-travel-travel-2')), findsOneWidget);
    });

    testWidgets('an option: checked in the database\'s words, sent, listed, and withdrawn', (t) async {
      final api = desk()..deskTravelRows.add(fakeTravelRow(customer: 'Avery Lane'));
      await open(t, api);
      await tapKey(t, 'quote-travel-travel-1');
      expect(find.text('Option: Toronto Pearson to London Heathrow'), findsOneWidget);
      await tapKey(t, 'tq-send');
      expect(text(t, 'tq-problem'), 'Name the supplier (the hotel or the airline).');
      await typeIn(t, 'tq-supplier', 'Example Air');
      await tapKey(t, 'tq-send');
      expect(text(t, 'tq-problem'), 'Each line needs a description and an amount.');
      await typeIn(t, 'tq-label-0', 'Two business class seats, taxes included');
      await typeIn(t, 'tq-amount-0', '8400');
      await tapKey(t, 'tq-add-line');
      await typeIn(t, 'tq-label-1', 'CONCIERGE service');
      await typeIn(t, 'tq-amount-1', '250');
      expect(text(t, 'tq-total'), 'Total CA\$8,650.00');
      await typeIn(t, 'tq-days', '15');
      await tapKey(t, 'tq-send');
      expect(text(t, 'tq-problem'), 'A quote is valid for 1 to 14 days.');
      await typeIn(t, 'tq-days', '3');
      await tapKey(t, 'tq-send');
      expect(text(t, 'tq-problem'), 'Write the supplier\'s terms: what can be changed or refunded.');
      expect(api.calls.where((c) => c.startsWith('adminQuoteTravel')), isEmpty);
      await typeIn(t, 'tq-terms', 'Changes for a fee of \$300 per person; no refunds.');
      await tapKey(t, 'tq-send');
      expect(api.calls, contains('adminQuoteTravel travel-1 Example Air 3'));
      expect(snack(), 'Sent. The customer sees it in the app.');
      expect(text(t, 'travel-status-travel-1'), 'Quoted: waiting for the customer');
      expect(find.byKey(const Key('quote-travel-travel-1')), findsOneWidget, reason: 'another option can be sent');
      expect(find.byKey(const Key('close-travel-travel-1')), findsOneWidget);
      expect(find.textContaining('Example Air · CA\$8,650.00 · open until '), findsOneWidget);
      await tapKey(t, 'withdraw-travel-1-q1');
      expect(api.calls, contains('adminWithdrawTravelQuote travel-1-q1'));
      expect(snack(), 'Withdrawn. The customer no longer sees it.');
      expect(text(t, 'travel-status-travel-1'), 'New: no option sent yet');
      expect(find.text('Example Air · CA\$8,650.00 · withdrawn'), findsOneWidget);
      expect(find.byKey(const Key('withdraw-travel-1-q1')), findsNothing, reason: 'only an open option is withdrawn');
    });

    testWidgets('closing needs a reason the customer reads', (t) async {
      final api = desk()..deskTravelRows.add(fakeTravelRow(customer: 'Avery Lane'));
      await open(t, api);
      await tapKey(t, 'close-travel-travel-1');
      await answer(t, 'no');
      expect(snack(), 'Say why, so the customer knows.');
      await tapKey(t, 'close-travel-travel-1');
      await answer(t, 'No seats that week.');
      expect(api.calls, contains('adminCloseTravel travel-1 No seats that week.'));
      expect(snack(), 'Closed. The customer sees why.');
      expect(find.byKey(const Key('travel-travel-1')), findsNothing, reason: 'no longer open');
    });

    testWidgets('accepted: to book, then marked booked with the supplier\'s reference', (t) async {
      final api = desk()
        ..deskTravelRows.add(fakeTravelRow(status: 'accepted', customer: 'Avery Lane',
            quotes: [fakeTravelQuoteRow(status: 'accepted')]));
      await open(t, api);
      expect(text(t, 'travel-status-travel-1'), 'To book: Example Air · CA\$8,650.00');
      expect(find.byKey(const Key('quote-travel-travel-1')), findsNothing);
      expect(find.byKey(const Key('close-travel-travel-1')), findsNothing);
      await tapKey(t, 'booked-travel-travel-1');
      expect(find.text('Booked with Example Air'), findsOneWidget);
      await answer(t, 'AB');
      expect(snack(), 'Enter the supplier\'s booking reference.');
      await tapKey(t, 'booked-travel-travel-1');
      await answer(t, 'HX-2231');
      expect(api.calls, contains('adminMarkTravelBooked travel-1 HX-2231'));
      expect(snack(), 'Marked booked. The customer sees the reference.');
      expect(find.byKey(const Key('travel-travel-1')), findsNothing, reason: 'read again: no longer open');
      await tapKey(t, 'travel-all');
      expect(text(t, 'travel-status-travel-1'), 'Booked · reference HX-2231');
    });

    testWidgets('the desk can cancel even once accepted, with a reason; going back sends nothing', (t) async {
      final api = desk()
        ..deskTravelRows.add(fakeTravelRow(status: 'accepted', customer: 'Avery Lane',
            quotes: [fakeTravelQuoteRow(status: 'accepted')]));
      await open(t, api);
      await tapKey(t, 'cancel-travel-travel-1');
      await t.tap(find.text('Cancel').last);
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('cancelTravel')), isEmpty);
      await tapKey(t, 'cancel-travel-travel-1');
      await answer(t, 'The airline cancelled the flight.');
      expect(api.calls, contains('cancelTravel travel-1 The airline cancelled the flight.'));
      expect(snack(), 'Cancelled. The customer sees why.');
    });

    testWidgets('nothing waiting is said', (t) async {
      await open(t, desk());
      expect(find.text('No requests are waiting.'), findsOneWidget);
      expect(find.text('No stays are waiting or booked.'), findsOneWidget);
      expect(find.text('No host has listed a place yet.'), findsOneWidget);
    });
  });

  group('stays and places', () {
    testWidgets('a stay: who, when, the host, the deadline; cancelling needs a reason and costs the guest nothing',
        (t) async {
      final api = desk()..deskStayRows.add(fakeStayRow(guest: 'Avery', note: 'Arriving late.'));
      await open(t, api);
      expect(find.text('Lakeside villa · CA\$2,994.50'), findsOneWidget);
      expect(find.text('Fri, Dec 18 to Mon, Dec 21 · 3 nights · 2 guests · Muskoka, Ontario'), findsOneWidget);
      expect(find.text('For Avery Lane · avery@example.com · host Vale Villas · host@example.com'), findsOneWidget);
      expect(find.text('Note: Arriving late.'), findsOneWidget);
      expect(text(t, 'desk-stay-status-stay-1'), 'Waiting for the host · answer due Sun, Dec 6 · 3:00 PM ET');
      await tapKey(t, 'cancel-stay-stay-1');
      await answer(t, 'x');
      expect(snack(), 'Say why, so the guest knows.');
      await tapKey(t, 'cancel-stay-stay-1');
      await answer(t, 'The host cannot be reached.');
      expect(api.calls, contains('cancelStay stay-1 0 The host cannot be reached.'));
      expect(snack(), 'Cancelled, with no fee. The guest and the host see why.');
      expect(find.byKey(const Key('desk-stay-stay-1')), findsNothing);
      await tapKey(t, 'stays-all');
      expect(api.calls, contains('adminStays false'));
      expect(text(t, 'desk-stay-status-stay-1'), 'Cancelled by the desk: The host cannot be reached.');
      expect(find.byKey(const Key('cancel-stay-stay-1')), findsNothing);
    });

    testWidgets('a place: its host, address and standing; hidden with a note the host sees, and shown again',
        (t) async {
      final api = desk()..deskListingRows.add(fakeListingRow(openBookings: 2));
      await open(t, api);
      expect(find.text('Lakeside villa · Vale Villas · host@example.com'), findsOneWidget);
      expect(find.text('Villa · Muskoka, Ontario · CA\$800.00 a night · Up to 8 guests · 4 bedrooms · 2 nights or more'),
          findsOneWidget);
      expect(find.text('12 Shore Road, Port Carling'), findsOneWidget);
      expect(text(t, 'listing-standing-listing-1'), 'Shown to guests. · 2 open bookings');
      await tapKey(t, 'hide-listing-listing-1');
      await answer(t, '');
      expect(snack(), 'Say why, so the host knows.');
      await tapKey(t, 'hide-listing-listing-1');
      await answer(t, 'Photos needed.');
      expect(api.calls, contains('adminHideListing listing-1 true Photos needed.'));
      expect(snack(), 'Hidden. Bookings already made stand.');
      expect(text(t, 'listing-standing-listing-1'), 'Hidden by the desk: Photos needed. · 2 open bookings');
      await tapKey(t, 'show-listing-listing-1');
      expect(api.calls, contains('adminHideListing listing-1 false'));
      expect(snack(), 'Shown to guests again.');
      expect(text(t, 'listing-standing-listing-1'), 'Shown to guests. · 2 open bookings');
    });
  });

  testWidgets('a page that could not load says so and tries again', (t) async {
    final api = desk();
    t.view.physicalSize = const Size(1400, 1100);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(AdminApp(api: api, openUrl: (_) async {}));
    await t.pumpAndSettle();
    api.nextError = const ApiException('Could not load. Try again.');
    await t.tap(find.text('Travel'));
    await t.pumpAndSettle();
    expect(find.text('Could not load. Try again.'), findsOneWidget);
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.text('No requests are waiting.'), findsOneWidget);
  });
}
