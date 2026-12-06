import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_customer/app.dart';
import 'package:concierge_customer/screens/ride_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> start(WidgetTester t, {String? user = 'cust-1'}) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final api = FakeApi(userId: user);
  await t.pumpWidget(CustomerApp(api: api, refreshEvery: null));
  await t.pumpAndSettle();
  return api;
}

Future<void> reveal(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.drag(find.byType(Scrollable).first, const Offset(0, 3000));
    await t.pumpAndSettle();
  }
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).first, maxScrolls: 30);
  }
  await t.ensureVisible(f);
}

Future<void> choose(WidgetTester t, String field, String place) async {
  await t.drag(find.byType(Scrollable).first, const Offset(0, 3000));
  await t.pumpAndSettle();
  await reveal(t, find.byKey(Key(field)));
  await t.tap(find.byKey(Key(field)));
  await t.pumpAndSettle();
  await t.enterText(find.byKey(const Key('place-search')), place);
  await t.pumpAndSettle();
  await t.tap(find.descendant(of: find.byType(ListTile), matching: find.text(place)).first);
  await t.pumpAndSettle();
}

/// Scrolls the lazily built list until the widget exists, then taps it.
Future<void> tapKey(WidgetTester t, String key) async {
  await reveal(t, find.byKey(Key(key)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('signing in checks the form first, then opens the app', (t) async {
    final api = await start(t, user: null);
    expect(find.text('Sign in'), findsWidgets);
    await t.tap(find.byKey(const Key('submit')));
    await t.pump();
    expect(find.text('Enter your email address.'), findsOneWidget);
    expect(api.calls, isEmpty);
    await t.enterText(find.byKey(const Key('email')), 'avery@example.test');
    await t.enterText(find.byKey(const Key('password')), 'long enough');
    await t.tap(find.byKey(const Key('submit')));
    await t.pumpAndSettle();
    expect(api.calls.first, 'signIn avery@example.test');
    expect(find.text('Where to?'), findsOneWidget);
  });

  testWidgets('a wrong password is said in plain words', (t) async {
    final api = await start(t, user: null);
    api.nextError = const ApiException('That email and password do not match.');
    await t.enterText(find.byKey(const Key('email')), 'avery@example.test');
    await t.enterText(find.byKey(const Key('password')), 'long enough');
    await t.tap(find.byKey(const Key('submit')));
    await t.pumpAndSettle();
    expect(find.text('That email and password do not match.'), findsOneWidget);
  });

  testWidgets('what is missing is said before any price is asked for', (t) async {
    final api = await start(t);
    await tapKey(t, 'see-price');
    expect(find.text('Choose a pickup.'), findsOneWidget);
    expect(find.text('Choose a destination.'), findsOneWidget);
    expect(api.calls.where((c) => c.startsWith('quote')), isEmpty);
  });

  testWidgets('price, then book exactly that price; a retry uses the same key; a change gets a new one', (t) async {
    final api = await start(t);
    await choose(t, 'pickup', 'Yorkville Avenue');
    await choose(t, 'dropoff', 'Toronto Pearson, Terminal 3');
    await tapKey(t, 'see-price');
    expect(api.calls.lastWhere((c) => c.startsWith('quote')), 'quote black_suv trip now');
    expect(find.text('CA\$113.00'), findsOneWidget);
    expect(find.textContaining('estimated'), findsWidgets);
    expect(find.byKey(const Key('cancel-terms')), findsOneWidget);
    expect(find.textContaining('nothing is charged'), findsOneWidget);

    // The answer is lost: the retry carries the same key, so the server books once.
    api.bookError = const ApiException('Could not book. Check your connection and try again.');
    await tapKey(t, 'book');
    expect(find.text('Could not book. Check your connection and try again.'), findsOneWidget);
    final first = api.calls.last;
    expect(first, startsWith('book '));
    expect(first, endsWith(' 11300'));
    await tapKey(t, 'book');
    expect(api.calls.where((c) => c.startsWith('book ')).toList(), [first, first], reason: 'same key, same expected total');
    expect(find.byType(RideScreen), findsOneWidget);
  });

  testWidgets('changing anything drops the price and the key', (t) async {
    final api = await start(t);
    await choose(t, 'pickup', 'Yorkville Avenue');
    await choose(t, 'dropoff', 'Union Station');
    await tapKey(t, 'see-price');
    api.bookError = const ApiException('Could not book. Try again.');
    await tapKey(t, 'book');
    final firstKey = api.calls.last.split(' ')[1];
    await tapKey(t, 'car-executive');
    expect(find.byKey(const Key('book')), findsNothing, reason: 'the price shown was for another car');
    await tapKey(t, 'see-price');
    expect(api.calls.lastWhere((c) => c.startsWith('quote')), 'quote executive trip now');
    await tapKey(t, 'book');
    expect(api.calls.last.split(' ')[1], isNot(firstKey));
  });

  testWidgets('a changed price must be seen again before booking', (t) async {
    final api = await start(t);
    await choose(t, 'pickup', 'Yorkville Avenue');
    await choose(t, 'dropoff', 'Union Station');
    await tapKey(t, 'see-price');
    api.bookError = const ApiException('The price has changed to CA\$120.00. Check it and book again.');
    await tapKey(t, 'book');
    expect(find.textContaining('The price has changed'), findsOneWidget);
    expect(find.byKey(const Key('book')), findsNothing);
    expect(find.byKey(const Key('see-price')), findsOneWidget);
  });

  testWidgets('the database\'s own refusals are shown as they are', (t) async {
    final api = await start(t);
    api.onQuote = (_) => fakeQuote(errors: ['Reservations can be made up to 180 days ahead.']);
    await choose(t, 'pickup', 'Yorkville Avenue');
    await choose(t, 'dropoff', 'Union Station');
    await tapKey(t, 'see-price');
    expect(find.text('Reservations can be made up to 180 days ahead.'), findsOneWidget);
    expect(find.byKey(const Key('book')), findsNothing);
  });

  testWidgets('a reservation needs a time; by the hour starts at the minimum', (t) async {
    final api = await start(t);
    await t.tap(find.text('Reserve'));
    await t.pumpAndSettle();
    await t.tap(find.text('By the hour'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('dropoff')), findsNothing);
    await reveal(t, find.byKey(const Key('Hours (minimum 2)-value')));
    expect(t.widget<Text>(find.byKey(const Key('Hours (minimum 2)-value'))).data, '2');
    await choose(t, 'pickup', 'Yorkville Avenue');
    await tapKey(t, 'see-price');
    expect(find.text('Choose a date and time.'), findsOneWidget);
    expect(api.calls.where((c) => c.startsWith('quote')), isEmpty);
    // Prestige has a 3-hour minimum: choosing it raises the hours.
    await tapKey(t, 'car-prestige');
    await reveal(t, find.byKey(const Key('Hours (minimum 3)-value')));
    expect(t.widget<Text>(find.byKey(const Key('Hours (minimum 3)-value'))).data, '3');
  });

  testWidgets('trips: coming up first, then past, with what each cost', (t) async {
    final api = FakeApi(userId: 'c');
    api.rides.addAll([
      fakeRide(id: 'a', status: RideStatus.completed, at: DateTime.utc(2026, 11, 1)),
      fakeRide(id: 'b', status: RideStatus.cancelled, at: DateTime.utc(2026, 11, 2), cancellationCharged: 2500),
      fakeRide(id: 'c', status: RideStatus.accepted),
    ]);
    t.view.physicalSize = const Size(1170, 2532);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(CustomerApp(api: api, refreshEvery: null));
    await t.pumpAndSettle();
    await t.tap(find.text('Trips'));
    await t.pumpAndSettle();
    expect(find.text('UPCOMING'), findsOneWidget);
    expect(find.text('CA\$25.00'), findsOneWidget, reason: 'a cancelled ride shows its fee');
    final ys = [for (final k in ['c', 'a', 'b']) t.getTopLeft(find.byKey(Key('trip-$k'))).dy];
    expect(ys[0] < ys[1], isTrue);
  });

  group('a ride', () {
    Future<FakeApi> openRide(WidgetTester t, RideDetail d) async {
      final api = FakeApi(userId: 'c')..details[d.summary.id] = d;
      t.view.physicalSize = const Size(1170, 2532);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(ApiScope(api: api, child: MaterialApp(home: RideScreen(rideId: d.summary.id))));
      await t.pumpAndSettle();
      return api;
    }

    testWidgets('shows the chauffeur and car once accepted', (t) async {
      await openRide(t, fakeDetail());
      expect(find.text('Robin is confirmed'), findsOneWidget);
      expect(find.text('Black GMC Yukon Denali · WXYZ987'), findsOneWidget);
      await reveal(t, find.text('Booked.'));
      expect(find.text('Booked.'), findsOneWidget);
    });

    testWidgets('cancelling shows the fee first and sends exactly that fee', (t) async {
      final api = await openRide(t, fakeDetail());
      api.terms = const CancelTerms(true, 2500,
          'Cancelling now costs CA\$25.00: your chauffeur is assigned and it is less than 60 minutes before pickup.');
      await tapKey(t, 'cancel');
      expect(find.byKey(const Key('cancel-message')), findsOneWidget);
      expect(find.text('Cancel and pay CA\$25.00'), findsOneWidget);
      await t.tap(find.text('Keep the ride'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('cancel ')), isEmpty);
      await tapKey(t, 'cancel');
      await t.tap(find.byKey(const Key('confirm-cancel')));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('cancel ')), ['cancel ride-1 2500']);
    });

    testWidgets('a journey under way cannot be cancelled from the app', (t) async {
      await openRide(t, fakeDetail(status: RideStatus.inProgress));
      expect(find.byKey(const Key('cancel')), findsNothing);
    });

    testWidgets('no chauffeur: nothing charged', (t) async {
      await openRide(t, fakeDetail(status: RideStatus.noDriver, chauffeurName: null));
      expect(find.text('No chauffeur was free'), findsOneWidget);
      expect(find.textContaining('Nothing was charged'), findsOneWidget);
    });

    testWidgets('a ride that cannot be read says so with Try again', (t) async {
      final api = FakeApi(userId: 'c');
      await t.pumpWidget(ApiScope(api: api, child: const MaterialApp(home: RideScreen(rideId: 'missing'))));
      await t.pumpAndSettle();
      expect(find.text('This ride was not found.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });
  });
}
