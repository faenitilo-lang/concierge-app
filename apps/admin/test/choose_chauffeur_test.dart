import 'dart:async';

import 'package:concierge_admin/app.dart';
import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> cand(String id, String name, {bool pending = false, bool declined = false, Object? km = 2.4,
        bool online = true}) =>
    {
      'chauffeur_id': id, 'display_name': name, 'online': online, 'available': false, 'km': km,
      'vehicle': {'make': 'GMC', 'model': 'Yukon', 'colour': 'Black', 'plate': 'PLATE-$id'},
      'pending': pending, 'declined': declined,
    };

FakeApi desk(RideStatus status) => FakeApi(userId: 'a', role: 'admin')
  ..rides.addAll([fakeRide(id: 'x', status: status), fakeRide(id: 'y', status: RideStatus.accepted)]);

Future<void> openChooser(WidgetTester t, FakeApi api, {String filter = 'All'}) async {
  t.view.physicalSize = const Size(1400, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AdminApp(api: api, openUrl: (_) async {}));
  await t.pumpAndSettle();
  await t.tap(find.text(filter));
  await t.pumpAndSettle();
  expect(find.byKey(const Key('choose-y')), findsNothing, reason: 'a ride with a chauffeur');
  await t.tap(find.byKey(const Key('choose-x')));
  await t.pumpAndSettle();
}

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

void main() {
  for (final s in [RideStatus.searching, RideStatus.offered, RideStatus.noDriver]) {
    testWidgets('a ride ${s.db} can be given to a chauffeur', (t) async {
      final api = desk(s)..candidateRows['x'] = [cand('d1', 'Sam', pending: true, km: 0.1), cand('d2', 'Robin')];
      await openChooser(t, api);
      expect(api.calls, contains('rideCandidates x'));
      expect(find.text('Choose a chauffeur'), findsWidgets);
      expect(find.text('Black GMC Yukon · PLATE-d2\nOnline · 2.4 km away'), findsOneWidget);
      expect(find.text('Has the offer'), findsOneWidget);
      expect(t.widget<FilledButton>(find.byKey(const Key('offer-d1'))).onPressed, isNull);
      // Nearest first, as the database sent them.
      expect(t.getTopLeft(find.byKey(const Key('candidate-d1'))).dy,
          lessThan(t.getTopLeft(find.byKey(const Key('candidate-d2'))).dy));

      final before = api.calls.where((c) => c == 'allRides').length;
      await t.tap(find.byKey(const Key('offer-d2')));
      await t.pumpAndSettle();
      expect(api.calls, contains('offerRide x d2'));
      expect(find.byType(ListTile).evaluate().where((e) => e.widget.key == const Key('candidate-d1')), isEmpty,
          reason: 'back on Rides');
      expect(text(t, 'offered'), 'Offered to Robin.');
      expect(api.calls.where((c) => c == 'allRides').length, before + 1, reason: 'the list is read again');
    });
  }

  testWidgets('nobody can take it: said so', (t) async {
    final api = desk(RideStatus.searching)..candidateRows['x'] = [];
    await openChooser(t, api);
    expect(find.byKey(const Key('no-candidates')), findsOneWidget);
  });

  testWidgets('refused: the sentence, the list read again, nothing reported', (t) async {
    final api = desk(RideStatus.searching)..candidateRows['x'] = [cand('d2', 'Robin', declined: true, online: false)];
    await openChooser(t, api);
    expect(find.text('Black GMC Yukon · PLATE-d2\nOffline · 2.4 km away · declined earlier'), findsOneWidget);
    api.nextError = const ApiException('That chauffeur cannot take this ride now.');
    await t.tap(find.byKey(const Key('offer-d2')));
    await t.pumpAndSettle();
    expect(text(t, 'offer-error'), 'That chauffeur cannot take this ride now.');
    expect(api.calls.where((c) => c == 'rideCandidates x'), hasLength(2));
    expect(find.byKey(const Key('offered')), findsNothing);
    // The button works again.
    await t.tap(find.byKey(const Key('offer-d2')));
    await t.pumpAndSettle();
    expect(text(t, 'offered'), 'Offered to Robin.');
  });

  testWidgets('someone else gave it to the same chauffeur meanwhile: already', (t) async {
    final api = desk(RideStatus.offered)..candidateRows['x'] = [cand('d2', 'Robin')];
    await openChooser(t, api);
    api.candidateRows['x']!.first['pending'] = true;
    await t.tap(find.byKey(const Key('offer-d2')));
    await t.pumpAndSettle();
    expect(text(t, 'offered'), 'Robin already has the offer.');
  });

  testWidgets('one tap, one offer', (t) async {
    final api = desk(RideStatus.searching)..candidateRows['x'] = [cand('d2', 'Robin'), cand('d3', 'Lee')];
    await openChooser(t, api);
    final gate = api.offerGate = Completer<void>();
    // Both taps land before the screen redraws.
    await t.tap(find.byKey(const Key('offer-d2')));
    await t.tap(find.byKey(const Key('offer-d3')));
    await t.pump();
    expect(t.widget<FilledButton>(find.byKey(const Key('offer-d3'))).onPressed, isNull, reason: 'held while sending');
    gate.complete();
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('offerRide')), ['offerRide x d2']);
    expect((t.widget(find.byKey(const Key('offered'))) as Text).data, 'Offered to Robin.');
  });

  testWidgets('going back offers nothing', (t) async {
    final api = desk(RideStatus.searching)..candidateRows['x'] = [cand('d2', 'Robin')];
    await openChooser(t, api);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('offerRide')), isEmpty);
    expect(find.byKey(const Key('offered')), findsNothing);
  });
}
