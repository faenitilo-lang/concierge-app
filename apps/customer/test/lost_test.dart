import 'dart:async';

import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_customer/screens/account_screen.dart';
import 'package:concierge_customer/screens/lost_property.dart';
import 'package:concierge_customer/screens/ride_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> open(WidgetTester t, RideDetail d, {List<LostItem> items = const [], Object? error}) async {
  t.view.physicalSize = const Size(1170, 6000);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final api = FakeApi(userId: 'c')
    ..details['ride-1'] = d
    ..lostItems = List.of(items);
  await t.pumpWidget(ApiScope(api: api, child: const MaterialApp(home: RideScreen(rideId: 'ride-1'))));
  // The ride is asked for first; an error set now is the list's.
  api.nextError = error;
  await t.pumpAndSettle();
  return api;
}

RideDetail finished({String? until = '2027-01-04T20:00:00Z'}) =>
    fakeDetail(status: RideStatus.completed, chauffeurName: 'Sam', lostUntil: until);

bool enabled(WidgetTester t, String key) => t.widget<ButtonStyleButton>(find.byKey(Key(key))).onPressed != null;
String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;
Finder key(String k) => find.byKey(Key(k));

void main() {
  testWidgets('a finished ride asks whether something was left, until when, and what the chauffeur sees', (t) async {
    final api = await open(t, finished());
    expect(find.text('LEFT SOMETHING IN THE CAR?'), findsOneWidget);
    expect(text(t, 'lost-until'),
        'You can report it until Mon, Jan 4 · 3:00 PM ET. Your chauffeur sees what you left and your first name, '
        'never your phone number or email; the desk arranges the return with you.');
    expect(enabled(t, 'lost-send'), isTrue);
    expect(find.text('Ask the chauffeur to look'), findsOneWidget);
    expect(api.calls.where((c) => c == 'myLostItems'), hasLength(1));
  });

  testWidgets('nothing on a ride that is not finished, or too late with nothing reported', (t) async {
    final api = await open(t, fakeDetail(status: RideStatus.accepted));
    expect(key('lost-send'), findsNothing);
    expect(find.text('LEFT SOMETHING IN THE CAR?'), findsNothing);
    expect(api.calls, isNot(contains('myLostItems')));
  });

  testWidgets('nothing once it is too late and nothing was reported', (t) async {
    final api = await open(t, finished(until: null));
    expect(api.calls, contains('myLostItems'));
    expect(find.text('LEFT SOMETHING IN THE CAR?'), findsNothing);
  });

  testWidgets('too late, but what was reported still shows with its answer', (t) async {
    await open(t, finished(until: null), items: [
      fakeLost(status: LostStatus.found, chauffeurNote: 'In my glovebox'),
      fakeLost(id: 'lost-2', rideId: 'ride-9', description: 'Another ride'),
    ]);
    expect(find.text('LEFT SOMETHING IN THE CAR?'), findsOneWidget);
    expect(text(t, 'lost-says-lost-1'), 'Found: In my glovebox. The desk will arrange the return with you.');
    expect(text(t, 'lost-status-lost-1'), 'Found');
    expect(key('lost-lost-2'), findsNothing, reason: 'only this ride');
    expect(key('lost-send'), findsNothing);
    expect(key('lost-ride-lost-1'), findsNothing, reason: 'the ride is this page');
  });

  testWidgets('a report is checked, sent tidied, and then shown', (t) async {
    final api = await open(t, finished());
    await t.enterText(key('lost-text'), ' ab ');
    await t.tap(key('lost-send'));
    await t.pump();
    expect(text(t, 'lost-error'), 'Say what you left, and where if you know.');
    expect(api.calls.where((c) => c.startsWith('reportLostItem')), isEmpty);
    await t.enterText(key('lost-text'), '  A black umbrella, back seat  ');
    await t.tap(key('lost-send'));
    await t.pumpAndSettle();
    expect(api.calls, contains('reportLostItem ride-1|A black umbrella, back seat'));
    expect(text(t, 'lost-done'), 'Sent. We asked Sam to look.');
    expect(key('lost-error'), findsNothing);
    expect(text(t, 'lost-says-lost-1'), 'We asked Sam to look. Their answer shows here.');
    expect(t.widget<TextField>(key('lost-text')).controller!.text, '');
    await t.enterText(key('lost-text'), 'a black umbrella, BACK seat');
    await t.tap(key('lost-send'));
    await t.pumpAndSettle();
    expect(text(t, 'lost-done'), 'You already reported this. It is below.');
    expect(find.byType(LostItemTile), findsOneWidget);
  });

  testWidgets('while sending, the button waits and a second tap does nothing; a refusal is said', (t) async {
    final api = await open(t, finished());
    api.lostGate = Completer();
    await t.enterText(key('lost-text'), 'A black umbrella');
    await t.tap(key('lost-send'));
    await t.pump();
    expect(find.text('Sending…'), findsOneWidget);
    expect(enabled(t, 'lost-send'), isFalse);
    expect(t.widget<TextField>(key('lost-text')).enabled, isFalse);
    api.lostGate!.complete();
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('reportLostItem')), hasLength(1));
    expect(find.text('Ask the chauffeur to look'), findsOneWidget);
    api.lostGate = null;
    api.nextError = const ApiException('This ride already has three open reports. Add to one of them by writing to the desk.');
    await t.enterText(key('lost-text'), 'A scarf');
    await t.tap(key('lost-send'));
    await t.pumpAndSettle();
    expect(text(t, 'lost-error'),
        'This ride already has three open reports. Add to one of them by writing to the desk.');
    expect(key('lost-done'), findsNothing);
    expect(t.widget<TextField>(key('lost-text')).controller!.text, 'A scarf', reason: 'kept to try again');
  });

  testWidgets('a list that cannot load is said, and a report can still be sent', (t) async {
    await open(t, finished(), error: const ApiException('Could not load your reports.'));
    expect(text(t, 'lost-error'), 'Could not load your reports.');
    expect(enabled(t, 'lost-send'), isTrue);
  });

  testWidgets('Account > Lost property lists every report with its ride', (t) async {
    t.view.physicalSize = const Size(1170, 6000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final api = FakeApi(userId: 'c')..nextError = const ApiException('Could not load your reports.');
    await t.pumpWidget(ApiScope(api: api, child: const MaterialApp(home: LostPropertyScreen())));
    await t.pumpAndSettle();
    expect(find.text('Could not load your reports.'), findsOneWidget);
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(text(t, 'no-lost'), "Nothing reported. If you leave something in a car, say so on that ride's page.");
    api.lostItems = [fakeLost(status: LostStatus.returned, deskNote: 'Left at your hotel.', closed: true)];
    unawaited(t.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show());
    await t.pumpAndSettle();
    expect(text(t, 'lost-ride-lost-1'), 'Yorkville Avenue → Union Station · Sat, Dec 5 · 1:00 PM ET');
    expect(text(t, 'lost-says-lost-1'), 'Returned: Left at your hotel.');
    expect(key('no-lost'), findsNothing);
  });

  testWidgets('the account page opens it', (t) async {
    t.view.physicalSize = const Size(1170, 6000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final api = FakeApi(userId: 'c');
    await t.pumpWidget(ApiScope(api: api, child: const MaterialApp(home: AccountScreen())));
    await t.pumpAndSettle();
    await t.tap(key('open-lost'));
    await t.pumpAndSettle();
    expect(find.byType(LostPropertyScreen), findsOneWidget);
  });
}
