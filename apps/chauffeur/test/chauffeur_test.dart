import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_chauffeur/app.dart';
import 'package:concierge_chauffeur/drive_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime.utc(2026, 12, 5, 20);

Future<FakeApi> start(WidgetTester t, FakeApi api) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChauffeurApp(api: api, refreshEvery: null, now: () => now));
  await t.pumpAndSettle();
  return api;
}

OfferView offer(String id, {Duration left = const Duration(seconds: 45)}) =>
    OfferView(Offer(id, 'ride-$id', now.add(left)), fakeRide(id: 'ride-$id', status: RideStatus.offered));

void main() {
  testWidgets('a new account is asked to apply first', (t) async {
    await start(t, FakeApi(userId: 'u'));
    expect(find.text('How do you want to work with us?'), findsOneWidget);
    expect(find.byKey(const Key('tab-drive')), findsNothing);
  });

  testWidgets('going online: the database\'s refusal is shown', (t) async {
    final api = FakeApi(userId: 'd')
      ..partner = const PartnerStatus(role: 'chauffeur')
      ..chauffeur = const ChauffeurMe('d', 'Sam', false, false);
    await start(t, api);
    expect(find.text('Your account is waiting for approval.'), findsWidgets);
    await t.tap(find.byKey(const Key('online')));
    await t.pumpAndSettle();
    expect(api.calls, contains('setOnline true'));
    expect(find.byKey(const Key('notice')), findsOneWidget);
  });

  testWidgets('going online when approved', (t) async {
    final api = FakeApi(userId: 'd')
      ..partner = const PartnerStatus(role: 'chauffeur')
      ..chauffeur = const ChauffeurMe('d', 'Sam', true, false);
    await start(t, api);
    await t.tap(find.byKey(const Key('online')));
    await t.pumpAndSettle();
    expect(find.text('You are online'), findsOneWidget);
  });

  testWidgets('an offer shows the time left; accepting sends one answer', (t) async {
    final api = FakeApi(userId: 'd')
      ..partner = const PartnerStatus(role: 'chauffeur')
      ..chauffeur = const ChauffeurMe('d', 'Sam', true, true)
      ..offers.add(offer('o1'));
    await start(t, api);
    expect(find.text('45 s to answer'), findsOneWidget);
    await t.tap(find.byKey(const Key('accept-o1')));
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('respondOffer')), ['respondOffer o1 true']);
    expect(find.byKey(const Key('offer-o1')), findsNothing);
  });

  testWidgets('an offer that expired in the meantime is said, and cannot be answered once past', (t) async {
    final api = FakeApi(userId: 'd')
      ..partner = const PartnerStatus(role: 'chauffeur')
      ..chauffeur = const ChauffeurMe('d', 'Sam', true, true)
      ..offers.addAll([offer('o1'), offer('o2', left: const Duration(seconds: -5))])
      ..respondAnswer = (status: 'expired', message: 'This offer has expired.');
    await start(t, api);
    expect(t.widget<FilledButton>(find.byKey(const Key('accept-o2'))).onPressed, isNull);
    await t.tap(find.byKey(const Key('accept-o1')));
    await t.pumpAndSettle();
    expect(find.text('This offer has expired.'), findsOneWidget);
  });

  group('driving', () {
    Future<FakeApi> openDrive(WidgetTester t, RideStatus s) async {
      final api = FakeApi(userId: 'd')..details['ride-1'] = fakeDetail(status: s, side: 'chauffeur');
      t.view.physicalSize = const Size(1170, 2532);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(ApiScope(api: api, child: MaterialApp(key: ValueKey(s), home: const DriveScreen(rideId: 'ride-1'))));
      await t.pumpAndSettle();
      return api;
    }

    testWidgets('the guest\'s first name only, and the one next step', (t) async {
      final api = await openDrive(t, RideStatus.accepted);
      expect(find.textContaining('Avery · 1 passenger'), findsOneWidget);
      expect(find.text('Start driving to the pickup'), findsOneWidget);
      await t.tap(find.byKey(const Key('next-step')));
      await t.pumpAndSettle();
      expect(api.calls, contains('advance ride-1 en_route'));
    });

    testWidgets('each state offers exactly its next step', (t) async {
      for (final (s, label) in [
        (RideStatus.enRoute, 'I have arrived'),
        (RideStatus.arrived, 'Start the journey'),
        (RideStatus.inProgress, 'Complete the journey'),
      ]) {
        await openDrive(t, s);
        expect(find.text(label), findsOneWidget, reason: s.db);
        expect(find.byKey(const Key('give-back')), s == RideStatus.inProgress ? findsNothing : findsOneWidget);
      }
      await openDrive(t, RideStatus.completed);
      expect(find.byKey(const Key('next-step')), findsNothing);
    });

    testWidgets('a refused step is shown and the ride is read again', (t) async {
      final api = await openDrive(t, RideStatus.accepted);
      api.nextError = const ApiException('This ride is not ready for that step.');
      await t.tap(find.byKey(const Key('next-step')));
      await t.pumpAndSettle();
      expect(find.text('This ride is not ready for that step.'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('rideDetail')).length, 2);
    });

    testWidgets('giving a ride back sends the reason', (t) async {
      final api = await openDrive(t, RideStatus.accepted);
      await t.tap(find.byKey(const Key('give-back')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('reason')), 'Flat tyre');
      await t.tap(find.byKey(const Key('confirm-give-back')));
      await t.pumpAndSettle();
      expect(api.calls, contains('withdraw ride-1 Flat tyre'));
    });
  });
}
