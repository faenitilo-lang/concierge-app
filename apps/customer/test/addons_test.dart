import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_customer/screens/ride_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> open(WidgetTester t, FakeApi api) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(ApiScope(api: api, child: MaterialApp(key: UniqueKey(), home: const RideScreen(rideId: 'ride-1'))));
  await t.pumpAndSettle();
}

/// Brings a widget on screen without pulling the page down.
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

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

FakeApi ride({List<Map<String, Object?>>? options, List<Map<String, Object?>>? addons, bool canAdd = true}) =>
    FakeApi(userId: 'c')
      ..details['ride-1'] = fakeDetail()
      ..rideAddonRows['ride-1'] = {
        'can_add': canAdd,
        'offers': options ??
            [
              fakeOptionRow(),
              fakeOptionRow(id: 'offer-2', category: 'beauty', title: 'Makeup before you leave', provider: 'Glow Studio',
                  place: 'pickup', price: 15000),
            ],
        'addons': addons ?? <Map<String, Object?>>[],
      };

void main() {
  testWidgets('a ride that can take nothing, and has nothing, shows no add-ons', (t) async {
    final api = FakeApi(userId: 'c')..details['ride-1'] = fakeDetail();
    await open(t, api);
    expect(api.calls, contains('addonsForRide ride-1'));
    expect(find.text('ADD-ONS'), findsNothing);
  });

  testWidgets('nothing available at this ride\'s time: said', (t) async {
    await open(t, ride(options: []));
    await reveal(t, find.byKey(const Key('no-addons')));
    expect(find.text('No add-ons are available for this ride\'s time.'), findsOneWidget);
    expect(find.byKey(const Key('add-addon')), findsNothing);
  });

  testWidgets('choose one, see when and what it costs, add a note, ask: sent once with the total seen', (t) async {
    final api = ride();
    await open(t, api);
    await tapKey(t, 'add-addon');
    expect(find.text('Arrival portraits'), findsOneWidget);
    expect(find.text('Pike Studio · Photo and video'), findsOneWidget);
    expect(find.text('Mon, Dec 7 · 7:40 PM to 8:40 PM ET'), findsNWidgets(2));
    expect(find.text('Starts at the drop-off address when the ride arrives.'), findsOneWidget);
    expect(text(t, 'option-price-offer-1'), 'CA\$339.00 (CA\$300.00 + CA\$39.00 tax)');
    expect((t.widget(find.byKey(const Key('ask-addon'))) as FilledButton).onPressed, isNull, reason: 'choose first');
    await tapKey(t, 'option-offer-1');
    expect(find.text('Ask Pike Studio · CA\$339.00'), findsOneWidget);
    await reveal(t, find.byKey(const Key('addon-note')));
    await t.enterText(find.byKey(const Key('addon-note')), 'x' * 301);
    await t.pumpAndSettle();
    expect((t.widget(find.byKey(const Key('addon-note'))) as TextField).controller!.text.length, 300,
        reason: 'the note stops at 300 characters, as the database allows');
    await t.enterText(find.byKey(const Key('addon-note')), ' Two of us. ');
    await tapKey(t, 'ask-addon');
    final sent = api.calls.where((c) => c.startsWith('requestAddon')).toList();
    expect(sent.length, 1);
    expect(sent.single, matches(RegExp(r'^requestAddon ride-1 offer-1 \S+ 33900 Two of us\.$')));
    // Back on the ride: the request, where it stands, and that it can be cancelled.
    expect(text(t, 'addons-notice'), 'Sent. The partner answers in the app; you see it here.');
    expect(text(t, 'addon-status-addon-1'), 'Waiting for the partner');
    expect(find.text('Pike Studio · CA\$339.00'), findsOneWidget);
    expect(find.text('Pearson T3 · 6301 Silver Dart Dr'), findsOneWidget);
    expect(find.text('Add to this ride (1 available)'), findsOneWidget);
  });

  testWidgets('a refusal is said; the same choice retried keeps its key; another choice gets a new one', (t) async {
    final api = ride();
    await open(t, api);
    await tapKey(t, 'add-addon');
    await tapKey(t, 'option-offer-1');
    api.nextError = const ApiException('This partner is booked at that time. Choose another.');
    await tapKey(t, 'ask-addon');
    expect(text(t, 'addon-error'), 'This partner is booked at that time. Choose another.');
    expect(api.calls.last, 'addonsForRide ride-1', reason: 'the options are read again');
    api.nextError = const ApiException('Could not send the request. Check your connection and try again.');
    await tapKey(t, 'ask-addon');
    final keys = [for (final c in api.calls.where((c) => c.startsWith('requestAddon'))) c.split(' ')[3]];
    expect(keys[0], keys[1], reason: 'a retry is the same request');
    await tapKey(t, 'option-offer-2');
    await tapKey(t, 'ask-addon');
    final last = api.calls.lastWhere((c) => c.startsWith('requestAddon'));
    expect(last, startsWith('requestAddon ride-1 offer-2 '));
    expect(last.split(' ')[3], isNot(keys[0]), reason: 'another add-on is another request');
  });

  testWidgets('a price that changed: said in the database\'s words, and the new price is shown', (t) async {
    final api = ride();
    await open(t, api);
    await tapKey(t, 'add-addon');
    await tapKey(t, 'option-offer-1');
    (api.rideAddonRows['ride-1']!['offers'] as List)[0] = fakeOptionRow(price: 35000);
    await tapKey(t, 'ask-addon');
    expect(text(t, 'addon-error'), 'The price is now CA\$395.50. Check it and try again.');
    expect(text(t, 'option-price-offer-1'), 'CA\$395.50 (CA\$350.00 + CA\$45.50 tax)');
    expect(find.text('Ask Pike Studio · CA\$395.50'), findsOneWidget);
    final first = api.calls.lastWhere((c) => c.startsWith('requestAddon')).split(' ')[3];
    await tapKey(t, 'ask-addon');
    final again = api.calls.lastWhere((c) => c.startsWith('requestAddon'));
    expect(again.split(' ')[4], '39550');
    expect(again.split(' ')[3], isNot(first), reason: 'a new price is a new request');
  });

  testWidgets('add-ons and what happened to each; cancelling asks first and is said', (t) async {
    final api = ride(addons: [
      fakeAddonRow(id: 'a', status: 'requested'),
      fakeAddonRow(id: 'b', title: 'Spa', status: 'declined', declineReason: 'Booked at a wedding.'),
      fakeAddonRow(id: 'c', title: 'Butler', status: 'accepted', canCancel: false,
          cancelMessage: 'Less than 24 hours to go: ask the desk to cancel it.'),
      fakeAddonRow(id: 'd', title: 'Chef', status: 'cancelled', cancelledBy: 'system',
          cancelReason: 'The ride was cancelled.'),
    ]);
    await open(t, api);
    await reveal(t, find.byKey(const Key('addon-d')));
    expect(text(t, 'addon-status-b'), 'Declined: Booked at a wedding.');
    expect(text(t, 'addon-status-c'), 'Confirmed');
    expect(text(t, 'addon-late-c'), 'Less than 24 hours to go: ask the desk to cancel it.');
    expect(find.byKey(const Key('cancel-addon-c')), findsNothing);
    expect(text(t, 'addon-status-d'), 'Cancelled: The ride was cancelled.');
    expect(find.byKey(const Key('cancel-addon-b')), findsNothing);
    await tapKey(t, 'cancel-addon-a');
    expect(find.text('Cancelling is free.'), findsOneWidget);
    await t.tap(find.text('Keep it'));
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('cancelAddon')), isEmpty);
    await tapKey(t, 'cancel-addon-a');
    await t.tap(find.byKey(const Key('confirm-cancel-addon')));
    await t.pumpAndSettle();
    expect(api.calls, contains('cancelAddon a'));
    expect(text(t, 'addons-notice'), 'Cancelled.');
    expect(text(t, 'addon-status-a'), 'Cancelled');
  });

  testWidgets('a refusal to cancel is shown as the database says it', (t) async {
    final api = ride(addons: [fakeAddonRow(id: 'a', status: 'accepted')]);
    await open(t, api);
    await tapKey(t, 'cancel-addon-a');
    api.nextError = const ApiException('Less than 24 hours to go: ask the desk to cancel it.');
    await t.tap(find.byKey(const Key('confirm-cancel-addon')));
    await t.pumpAndSettle();
    expect(text(t, 'addons-notice'), 'Less than 24 hours to go: ask the desk to cancel it.');
  });

  testWidgets('a ride that has begun lists its add-ons but offers no more', (t) async {
    await open(t, ride(canAdd: false, addons: [fakeAddonRow(id: 'a', status: 'completed')]));
    await reveal(t, find.byKey(const Key('addon-a')));
    expect(text(t, 'addon-status-a'), 'Done');
    expect(find.byKey(const Key('add-addon')), findsNothing);
    expect(find.byKey(const Key('no-addons')), findsNothing);
  });

  testWidgets('could not load the add-ons: said, and tried again; a server without them says nothing', (t) async {
    final api = FakeApi(userId: 'c')..details['ride-1'] = fakeDetail();
    t.view.physicalSize = const Size(1170, 2532);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(ApiScope(api: api, child: const MaterialApp(home: RideScreen(rideId: 'ride-1'))));
    expect(api.calls, ['rideDetail ride-1']);
    api.nextError = const ApiException('Could not load the add-ons. Try again.');
    await t.pumpAndSettle();
    await reveal(t, find.byKey(const Key('addons-error')));
    expect(text(t, 'addons-error'), 'Could not load the add-ons. Try again.');
    api.rideAddonRows['ride-1'] = {'can_add': true, 'offers': [fakeOptionRow()], 'addons': <Object?>[]};
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('add-addon')), findsOneWidget);

    final api2 = FakeApi(userId: 'c')..details['ride-1'] = fakeDetail();
    await t.pumpWidget(ApiScope(api: api2, child: MaterialApp(key: UniqueKey(), home: const RideScreen(rideId: 'ride-1'))));
    api2.nextError = const ApiException('This is not set up on this server yet.', notSetUp: true);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('addons-error')), findsNothing);
    expect(find.text('This is not set up on this server yet.'), findsNothing);
  });
}
