import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_chauffeur/drive_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chauffeur_test.dart' show start, now;

String text(WidgetTester t, Key key) => (t.widget(find.byKey(key)) as Text).data!;

Future<void> drive(WidgetTester t, RideDetail d) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(ApiScope(api: FakeApi(userId: 'd')..details['ride-1'] = d,
      child: const MaterialApp(home: DriveScreen(rideId: 'ride-1'))));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('an offer shows the guest\'s note before it is accepted; one without a note shows none', (t) async {
    final api = FakeApi(userId: 'd')
      ..partner = const PartnerStatus(role: 'chauffeur')
      ..chauffeur = const ChauffeurMe('d', 'Sam', true, true)
      ..offers.addAll([
        OfferView(Offer('o1', 'ride-o1', now.add(const Duration(seconds: 45))),
            fakeRide(id: 'ride-o1', status: RideStatus.offered, note: 'Flight AC 101. Child seat.')),
        OfferView(Offer('o2', 'ride-o2', now.add(const Duration(seconds: 45))),
            fakeRide(id: 'ride-o2', status: RideStatus.offered)),
      ]);
    await start(t, api);
    expect(text(t, const Key('offer-note-o1')), 'Guest\'s note: Flight AC 101. Child seat.');
    expect(find.byKey(const Key('offer-note-o2')), findsNothing);
  });

  testWidgets('driving: the note is on the ride\'s page', (t) async {
    await drive(t, fakeDetail(side: 'chauffeur', note: 'Sign: LANE'));
    expect(find.descendant(of: find.byKey(const Key('drive-note')), matching: find.text('Sign: LANE')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('drive-note')), matching: find.text('Guest\'s note')), findsOneWidget);
  });

  testWidgets('driving: no note, nothing shown', (t) async {
    await drive(t, fakeDetail(side: 'chauffeur'));
    expect(find.byKey(const Key('drive-note')), findsNothing);
  });
}
