import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_customer/app.dart';
import 'package:concierge_customer/screens/business_screens.dart';
import 'package:concierge_customer/screens/journey_request_screen.dart';
import 'package:concierge_customer/screens/journey_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime.utc(2026, 12, 5, 20);
const northwind = BusinessAccountSummary('acct-1', 'Northwind Capital', AccountStatus.active, true);

void phone(WidgetTester t) {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

Future<FakeApi> startApp(WidgetTester t, FakeApi api) async {
  phone(t);
  await t.pumpWidget(CustomerApp(key: UniqueKey(), api: api, refreshEvery: null));
  await t.pumpAndSettle();
  return api;
}

Future<void> pumpScreen(WidgetTester t, FakeApi api, Widget screen) async {
  phone(t);
  await t.pumpWidget(
    ApiScope(
      api: api,
      child: MaterialApp(key: UniqueKey(), home: screen),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> reveal(WidgetTester t, Finder f) async {
  final list = find.byType(Scrollable).first;
  if (f.evaluate().isEmpty) {
    await t.drag(list, const Offset(0, 3000));
    await t.pumpAndSettle();
  }
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(f, 300, scrollable: list, maxScrolls: 30);
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
}

Future<void> tapKey(WidgetTester t, String key) async {
  await reveal(t, find.byKey(Key(key)));
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

Future<void> choosePlace(WidgetTester t, String field, String place) async {
  await tapKey(t, field);
  await t.enterText(find.byKey(const Key('place-search')), place);
  await t.pumpAndSettle();
  await t.tap(find.descendant(of: find.byType(ListTile), matching: find.text(place)).first);
  await t.pumpAndSettle();
}

/// Times picked on the request form, without the phone's pickers.
DateTime? nextWhen = now.add(const Duration(days: 3));
Future<DateTime?> fakeWhen(BuildContext _, String _, DateTime _) async => nextWhen;

void main() {
  setUp(() => nextWhen = now.add(const Duration(days: 3)));

  group('billing a ride to a business account', () {
    testWidgets('without an account there is nothing to choose', (t) async {
      await startApp(t, FakeApi(userId: 'c'));
      expect(find.byKey(const Key('bill-to')), findsNothing);
    });

    testWidgets('an active account can be chosen; the booking carries it', (t) async {
      final api = FakeApi(userId: 'c')
        ..accounts.addAll([
          northwind,
          const BusinessAccountSummary('acct-2', 'Waiting Co', AccountStatus.pending, true),
        ]);
      await startApp(t, api);
      await choosePlace(t, 'pickup', 'Yorkville Avenue');
      await choosePlace(t, 'dropoff', 'Union Station');
      await reveal(t, find.byKey(const Key('bill-to')));
      await t.tap(find.byKey(const Key('bill-to')));
      await t.pumpAndSettle();
      expect(find.text('Waiting Co'), findsNothing, reason: 'only active accounts');
      await t.tap(find.text('Northwind Capital').last);
      await t.pumpAndSettle();
      await tapKey(t, 'see-price');
      await tapKey(t, 'book');
      expect(api.calls.where((c) => c.startsWith('book ')).single, endsWith('on acct-1'));
    });
  });

  group('asking for a quote', () {
    Future<FakeApi> openForm(WidgetTester t, {List<BusinessAccountSummary> accounts = const []}) async {
      final api = FakeApi(userId: 'c');
      await pumpScreen(t, api, JourneyRequestScreen(accounts: accounts, now: () => now, pickWhen: fakeWhen));
      return api;
    }

    Future<void> fill(WidgetTester t) async {
      await tapKey(t, 'occasion-wedding');
      await choosePlace(t, 'j-pickup', 'Yorkville Avenue');
      await tapKey(t, 'j-starts');
      await reveal(t, find.byKey(const Key('j-notes')));
      await t.enterText(find.byKey(const Key('j-notes')), 'Two black SUVs for the bridal party.');
      await t.pumpAndSettle();
    }

    testWidgets('the form says what is missing before anything is sent', (t) async {
      final api = await openForm(t);
      await tapKey(t, 'j-send');
      expect(find.text('Choose the occasion.'), findsOneWidget);
      await tapKey(t, 'occasion-airport');
      await choosePlace(t, 'j-pickup', 'Yorkville Avenue');
      nextWhen = now.add(const Duration(hours: 5));
      await tapKey(t, 'j-starts');
      await tapKey(t, 'j-send');
      expect(
        find.text('Bespoke journeys are arranged at least 24 hours ahead. For sooner, book a ride.'),
        findsOneWidget,
      );
      expect(api.calls.where((c) => c.startsWith('requestJourney')), isEmpty);
    });

    testWidgets('a failed send is retried with the same key; a change makes a new one', (t) async {
      final api = await openForm(t, accounts: [northwind]);
      await fill(t);
      await tapKey(t, 'Cars-plus');
      api.nextError = const ApiException('Could not send your request. Try again.');
      await tapKey(t, 'j-send');
      expect(find.text('Could not send your request. Try again.'), findsOneWidget);
      api.nextError = const ApiException('Could not send your request. Try again.');
      await tapKey(t, 'j-send');
      final sent = api.calls.where((c) => c.startsWith('requestJourney')).toList();
      expect(sent.length, 2);
      expect(sent[0], sent[1]);
      expect(sent[0], endsWith('wedding 2'));
      await t.enterText(find.byKey(const Key('j-notes')), 'Two black SUVs for the bridal party, ribbons on both.');
      await t.pumpAndSettle();
      api.nextError = const ApiException('Could not send your request. Try again.');
      await tapKey(t, 'j-send');
      final afterNotes = api.calls.where((c) => c.startsWith('requestJourney')).last;
      expect(afterNotes.split(' ')[1], isNot(sent[0].split(' ')[1]), reason: 'new notes are a new request');
      await tapKey(t, 'Passengers-plus');
      await tapKey(t, 'j-send');
      final third = api.calls.where((c) => c.startsWith('requestJourney')).last;
      expect(third.split(' ')[1], isNot(afterNotes.split(' ')[1]));
      expect(find.byKey(const Key('j-send')), findsNothing, reason: 'closed once sent');
    });

    testWidgets('a request can be billed to an account', (t) async {
      final api = await openForm(t, accounts: [northwind]);
      await fill(t);
      await reveal(t, find.byKey(const Key('j-bill-to')));
      await t.tap(find.byKey(const Key('j-bill-to')));
      await t.pumpAndSettle();
      await t.tap(find.text('Northwind Capital').last);
      await t.pumpAndSettle();
      await tapKey(t, 'j-send');
      expect(api.calls.where((c) => c.startsWith('requestJourney')).single, endsWith('acct-1'));
    });

    testWidgets('the Book tab opens the form', (t) async {
      await startApp(t, FakeApi(userId: 'c'));
      await tapKey(t, 'bespoke');
      expect(find.text('A bespoke journey'), findsOneWidget);
    });
  });

  group('a journey and its quotes', () {
    Future<FakeApi> open(WidgetTester t, Journey j, {CancelTerms? terms}) async {
      final api = FakeApi(userId: 'c')..journeys.add(j);
      if (terms != null) api.journeyTerms = terms;
      await pumpScreen(t, api, JourneyScreen(journeyId: j.id));
      return api;
    }

    testWidgets('accepting asks first, then sends the total that was shown', (t) async {
      final api = await open(
        t,
        fakeJourney(
          quotes: [
            fakeJourneyQuote(),
            fakeJourneyQuote(id: 'q2', subtotal: 150000),
          ],
        ),
      );
      expect(find.text('Your quote is ready. Accept it to book.'), findsOneWidget);
      expect(find.text('Includes gratuity.'), findsNWidgets(2));
      await tapKey(t, 'accept-q1');
      expect(find.text('Accept ${formatCad(192100)}?'), findsOneWidget);
      await t.tap(find.text('Not yet'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('acceptJourneyQuote')), isEmpty);
      await tapKey(t, 'accept-q1');
      await t.tap(find.byKey(const Key('confirm-accept')));
      await t.pumpAndSettle();
      expect(api.calls, contains('acceptJourneyQuote q1 192100'));
      expect(api.calls.where((c) => c == 'myJourneys').length, 2);
    });

    testWidgets('an expired quote says so and cannot be accepted', (t) async {
      await open(t, fakeJourney(quotes: [fakeJourneyQuote(status: 'expired')]));
      expect(find.text('This quote has expired. Ask the desk for a new one.'), findsOneWidget);
      expect(find.byKey(const Key('accept-q1')), findsNothing);
    });

    testWidgets('a closed request says why', (t) async {
      await open(
        t,
        fakeJourney(status: JourneyStatus.closed, quotes: const [], closedNote: 'No cars free that weekend.'),
      );
      expect(find.text('The desk could not arrange this journey: No cars free that weekend.'), findsOneWidget);
      expect(find.byKey(const Key('j-cancel')), findsNothing);
    });

    testWidgets('a booked journey shows what was booked; cancelling shows the fee first', (t) async {
      final api = await open(
        t,
        fakeJourney(
          status: JourneyStatus.booked,
          quotes: [fakeJourneyQuote(status: 'accepted')],
          acceptedQuoteId: 'q1',
        ),
        terms: const CancelTerms(
          true,
          50000,
          'Cancelling now costs CA\$500.00: it is less than 72 hours before the journey.',
        ),
      );
      expect(find.text('Your booking'.toUpperCase()), findsOneWidget);
      expect(find.byKey(const Key('accept-q1')), findsNothing);
      await tapKey(t, 'j-cancel');
      expect(find.byKey(const Key('j-cancel-message')), findsOneWidget);
      expect(find.text('Cancel and pay ${formatCad(50000)}'), findsOneWidget);
      await t.tap(find.byKey(const Key('j-confirm-cancel')));
      await t.pumpAndSettle();
      expect(api.calls, contains('cancelJourney j1 50000'));
    });

    testWidgets('a journey that has started cannot be cancelled here; the sentence is shown', (t) async {
      final api = await open(
        t,
        fakeJourney(
          status: JourneyStatus.booked,
          quotes: [fakeJourneyQuote(status: 'accepted')],
          acceptedQuoteId: 'q1',
        ),
        terms: const CancelTerms(false, 0, 'Your journey has started. Call the desk.'),
      );
      await tapKey(t, 'j-cancel');
      expect(find.text('Your journey has started. Call the desk.'), findsOneWidget);
      expect(find.byKey(const Key('j-notice')), findsOneWidget);
      expect(find.byKey(const Key('j-confirm-cancel')), findsNothing);
      expect(api.calls.where((c) => c.startsWith('cancelJourney')), isEmpty);
    });
  });

  group('who drives a booked journey', () {
    Map<String, Object?> car(String plate) => {'make': 'GMC', 'model': 'Yukon', 'colour': 'Black', 'plate': plate};
    Journey booked(List<Map<String, Object?>> crew, {JourneyStatus status = JourneyStatus.booked, int vehicles = 2}) =>
        fakeJourney(
          status: status,
          quotes: [fakeJourneyQuote(status: 'accepted')],
          acceptedQuoteId: 'q1',
          chauffeurs: crew,
          vehicles: vehicles,
        );
    // The whole page at once: a list builds only what is on screen.
    Future<void> show(WidgetTester t, Journey j) async {
      await pumpScreen(t, FakeApi(userId: 'c')..journeys.add(j), const JourneyScreen(journeyId: 'j1'));
      t.view.physicalSize = const Size(1170, 6000);
      await t.pumpAndSettle();
    }
    String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

    testWidgets('nobody yet: the desk is choosing', (t) async {
      await show(t, booked([]));
      expect(find.text('YOUR CHAUFFEURS'), findsOneWidget);
      expect(text(t, 'j-drivers-waiting'), 'The desk is choosing your chauffeurs. Names and cars appear here once they accept.');
    });

    testWidgets('one of two accepted: name and car, and the other car still being arranged', (t) async {
      await show(t, booked([{'name': 'Sam', 'status': 'accepted', 'car': car('JRNY01')}]));
      expect(find.text('Sam'), findsOneWidget);
      expect(find.text('Black GMC Yukon · JRNY01'), findsOneWidget);
      expect(text(t, 'j-drivers-waiting'), 'The desk is choosing the chauffeur for the other car.');
      await show(t, booked([{'name': 'Sam', 'status': 'accepted', 'car': car('JRNY01')}], vehicles: 3));
      expect(text(t, 'j-drivers-waiting'), 'The desk is choosing the chauffeur for the other 2 cars.');
    });

    testWidgets('every car given; only accepted chauffeurs are shown even if more arrive', (t) async {
      await show(t, booked([
            {'name': 'Sam', 'status': 'accepted', 'car': car('JRNY01')},
            {'name': 'Robin', 'status': 'accepted', 'car': car('JRNY02')},
            {'name': 'Lee', 'status': 'offered', 'car': car('JRNY03')},
          ]));
      expect(find.text('Robin'), findsOneWidget);
      expect(find.text('Lee'), findsNothing);
      expect(find.byKey(const Key('j-drivers-waiting')), findsNothing);
    });

    testWidgets('completed: who drove it, nothing more being arranged; a quote has no section', (t) async {
      await show(t, booked([{'name': 'Sam', 'status': 'accepted'}], status: JourneyStatus.completed));
      expect(find.text('Sam'), findsOneWidget);
      expect(find.byKey(const Key('j-drivers-waiting')), findsNothing);
      await show(t, fakeJourney());
      expect(find.text('YOUR CHAUFFEURS'), findsNothing);
    });
  });

  group('trips', () {
    testWidgets('journeys are listed above rides', (t) async {
      final api = FakeApi(userId: 'c')..journeys.add(fakeJourney());
      api.rides.add(fakeRide());
      await startApp(t, api);
      await t.tap(find.text('Trips'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('journey-j1')), findsOneWidget);
      expect(find.byKey(const Key('trip-ride-1')), findsOneWidget);
    });

    testWidgets('if journeys fail to load, rides still show', (t) async {
      final api = _JourneysFail(userId: 'c')..rides.add(fakeRide());
      await startApp(t, api);
      await t.tap(find.text('Trips'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('journeys-error')), findsOneWidget);
      expect(find.byKey(const Key('trip-ride-1')), findsOneWidget);
    });
  });

  group('business accounts', () {
    testWidgets('applying: the form checks first; the account then waits for the desk', (t) async {
      final api = await startApp(t, FakeApi(userId: 'c'));
      await t.tap(find.text('Account'));
      await t.pumpAndSettle();
      await tapKey(t, 'open-business');
      await t.enterText(find.byKey(const Key('b-name')), 'Northwind Capital');
      await t.enterText(find.byKey(const Key('b-email')), 'ap@');
      await tapKey(t, 'b-send');
      expect(find.text('Enter the email invoices go to.'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('applyBusiness')), isEmpty);
      await t.enterText(find.byKey(const Key('b-email')), 'ap@northwind.test');
      await tapKey(t, 'b-send');
      expect(api.calls, contains('applyBusiness Northwind Capital ap@northwind.test'));
      expect(find.text('Waiting for the desk · admin'), findsOneWidget);
      expect(find.text('Change your application'), findsOneWidget);
    });

    BusinessOverview overview({bool admin = true}) => BusinessOverview(
      id: 'acct-1',
      name: 'Northwind Capital',
      status: AccountStatus.active,
      isAdmin: admin,
      billingEmail: 'ap@northwind.test',
      termsDays: 30,
      members: admin
          ? const [
              BusinessMember('u-me', 'Morgan Reid', 'finance@example.test', true, true),
              BusinessMember('u-2', 'Jamie Cole', 'assistant@example.test', false, false),
            ]
          : const [],
      rides: [AccountRide(fakeRide(), 'Jamie Cole', true)],
      invoices: admin ? [fakeInvoice()] : const [],
    );

    testWidgets('an admin sees people, rides and invoices; adds and removes people', (t) async {
      final api = FakeApi(userId: 'c')..overviews['acct-1'] = overview();
      await pumpScreen(t, api, const BusinessAccountScreen(accountId: 'acct-1'));
      expect(find.text('assistant@example.test · booker'), findsOneWidget);
      expect(find.text('Leave'), findsOneWidget);
      expect(find.textContaining('Jamie Cole · Confirmed · invoiced'), findsOneWidget);
      await tapKey(t, 'invoice-inv-1');
      expect(find.text('Nov 12 · Yorkville Avenue → Union Station · Jamie Cole · cancellation fee'), findsOneWidget);
      expect(find.text(formatCad(13800)), findsWidgets);
      await tapKey(t, 'add-member');
      await t.enterText(find.byKey(const Key('member-email')), 'driver1@example.test');
      await t.tap(find.byKey(const Key('member-admin')));
      await t.tap(find.byKey(const Key('confirm-member')));
      await t.pumpAndSettle();
      expect(api.calls, contains('addBusinessMember acct-1 driver1@example.test admin'));
      expect(find.text('Added.'), findsOneWidget);
      api.nextError = const ApiException('An account needs at least one admin.');
      await tapKey(t, 'remove-u-me');
      expect(find.text('An account needs at least one admin.'), findsOneWidget);
    });

    testWidgets('a booker sees only their rides: no people, no invoices', (t) async {
      final api = FakeApi(userId: 'c')..overviews['acct-1'] = overview(admin: false);
      await pumpScreen(t, api, const BusinessAccountScreen(accountId: 'acct-1'));
      expect(find.text('YOUR RIDES ON THE ACCOUNT'), findsOneWidget);
      expect(find.byKey(const Key('add-member')), findsNothing);
      expect(find.text('INVOICES'), findsNothing);
    });
  });
}

class _JourneysFail extends FakeApi {
  _JourneysFail({super.userId});
  @override
  Future<List<Journey>> myJourneys() async => throw const ApiException('Could not load your journeys. Try again.');
}
