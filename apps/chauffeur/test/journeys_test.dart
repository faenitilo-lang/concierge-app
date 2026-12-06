import 'dart:async';

import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_chauffeur/app.dart';
import 'package:concierge_chauffeur/journeys_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

FakeApi chauffeur(List<Map<String, Object?>> rows) => FakeApi(userId: 'p')
  ..partner = const PartnerStatus(role: 'chauffeur', approvedKinds: {PartnerKind.chauffeur})
  ..chauffeur = const ChauffeurMe('p', 'Sam', true, false)
  ..journeyOfferRows = rows;

Future<FakeApi> open(WidgetTester t, FakeApi api) async {
  t.view.physicalSize = const Size(1170, 4000);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChauffeurApp(api: api, refreshEvery: null, now: () => DateTime.utc(2026, 12, 5, 20)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('tab-journeys')));
  await t.pumpAndSettle();
  return api;
}

String status(WidgetTester t, String id) => (t.widget(find.byKey(Key('journey-status-$id'))) as Text).data!;

void main() {
  testWidgets('journeys to answer, accepted and taken back, with what the chauffeur needs', (t) async {
    final api = await open(t, chauffeur([
      fakeJourneyOffer(id: 'a'),
      fakeJourneyOffer(id: 'b', status: 'accepted', crew: ['Robin']),
      fakeJourneyOffer(id: 'c', status: 'withdrawn', withdrawnReason: 'The customer changed the car.'),
    ]));
    expect(api.calls, contains('myJourneyOffers'));
    expect(find.text('TO ANSWER'), findsOneWidget);
    expect(find.text('ACCEPTED'), findsOneWidget);
    expect(find.text('TAKEN BACK'), findsOneWidget);
    expect(status(t, 'a'), 'The desk asks you to drive this. Answer soon.');
    expect(status(t, 'b'), 'You are driving this journey.');
    expect(status(t, 'c'), 'Taken back by the desk: The customer changed the car.');
    expect(find.text('Yorkville Avenue → Casa Loma'), findsNWidgets(3));
    expect(find.text('Wed, Dec 16 · 3:00 PM to 9:00 PM ET'), findsNWidgets(3));
    expect(find.text('Wedding for Avery · 8 passengers · 2 bags · ${Category.blackSuv.label} · 2 cars'), findsNWidgets(3));
    expect(find.text('Pickup: 100 Yorkville Ave, Toronto, ON'), findsNWidgets(3));
    expect(find.text('Drop-off: 1 Austin Terrace, Toronto, ON'), findsNWidgets(3));
    expect(find.text('Your car: Black GMC Yukon · JRNY01'), findsNWidgets(3));
    expect((t.widget(find.byKey(const Key('journey-crew-b'))) as Text).data, 'Also driving: Robin');
    expect(find.byKey(const Key('journey-crew-a')), findsNothing);
    expect(find.text('“Two black SUVs for the bridal party, ribbons please.”'), findsNWidgets(3));
    expect(find.byKey(const Key('journey-accept-a')), findsOneWidget);
    expect(find.byKey(const Key('journey-accept-b')), findsNothing);
    expect(find.byKey(const Key('journey-decline-c')), findsNothing);
  });

  testWidgets('nothing yet: said, and no Taken back section', (t) async {
    await open(t, chauffeur([]));
    expect(find.text('Nothing to answer.'), findsOneWidget);
    expect(find.text('No journeys accepted.'), findsOneWidget);
    expect(find.text('TAKEN BACK'), findsNothing);
  });

  testWidgets('accepting: asked of the database, then read again', (t) async {
    final api = await open(t, chauffeur([fakeJourneyOffer(id: 'a')]));
    await t.tap(find.byKey(const Key('journey-accept-a')));
    await t.pumpAndSettle();
    expect(api.calls, contains('answerJourney a true'));
    expect(api.calls.where((c) => c == 'myJourneyOffers'), hasLength(2));
    expect(find.text('Accepted. The customer sees your name and car.'), findsOneWidget);
    expect(status(t, 'a'), 'You are driving this journey.');
  });

  testWidgets('declining asks why (optional), and Back declines nothing', (t) async {
    final api = await open(t, chauffeur([fakeJourneyOffer(id: 'a'), fakeJourneyOffer(id: 'b')]));
    await t.tap(find.byKey(const Key('journey-decline-a')));
    await t.pumpAndSettle();
    await t.tap(find.text('Back'));
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('answerJourney')), isEmpty);
    await t.tap(find.byKey(const Key('journey-decline-a')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('journey-decline-reason')), '  Away that weekend.  ');
    await t.tap(find.byKey(const Key('confirm-journey-decline')));
    await t.pumpAndSettle();
    expect(api.calls, contains('answerJourney a false|Away that weekend.'));
    expect(find.text('Declined. The desk is told.'), findsOneWidget);
    expect(find.byKey(const Key('journey-a')), findsNothing, reason: 'a declined offer is no longer listed');
    await t.tap(find.byKey(const Key('journey-decline-b')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('journey-decline-reason')), '   ');
    await t.tap(find.byKey(const Key('confirm-journey-decline')));
    await t.pumpAndSettle();
    expect(api.calls, contains('answerJourney b false'), reason: 'no reason sent when none was typed');
  });

  testWidgets('a refusal is said and the list is read again', (t) async {
    final api = await open(t, chauffeur([fakeJourneyOffer(id: 'a')]));
    api.nextError = const ApiException('This offer is no longer open.');
    await t.tap(find.byKey(const Key('journey-accept-a')));
    await t.pumpAndSettle();
    expect((t.widget(find.byKey(const Key('journeys-notice'))) as Text).data, 'This offer is no longer open.');
    expect(api.calls.where((c) => c == 'myJourneyOffers'), hasLength(2));
    expect(find.byKey(const Key('journey-accept-a')), findsOneWidget, reason: 'ready to try again');
  });

  testWidgets('a second tap while answering does nothing', (t) async {
    final api = await open(t, chauffeur([fakeJourneyOffer(id: 'a')]));
    api.journeyGate = Completer<void>();
    await t.tap(find.byKey(const Key('journey-accept-a')));
    await t.pump();
    await t.tap(find.byKey(const Key('journey-accept-a')), warnIfMissed: false);
    await t.tap(find.byKey(const Key('journey-decline-a')), warnIfMissed: false);
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    api.journeyGate!.complete();
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('answerJourney')), hasLength(1));
  });

  testWidgets('journeys that cannot be read: said, with Try again; a failed refresh keeps the list', (t) async {
    final api = chauffeur([fakeJourneyOffer(id: 'a')])
      ..nextError = const ApiException('Could not load your journeys. Check your connection and try again.');
    t.view.physicalSize = const Size(1170, 4000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(ApiScope(api: api, child: const MaterialApp(home: Scaffold(body: JourneysTab()))));
    await t.pumpAndSettle();
    expect(find.text('Could not load your journeys. Check your connection and try again.'), findsOneWidget);
    expect(find.byKey(const Key('journey-a')), findsNothing);
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('journey-a')), findsOneWidget);
    api.nextError = const ApiException('Could not load your journeys. Check your connection and try again.');
    await t.fling(find.byType(ListView).last, const Offset(0, 600), 1000);
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c == 'myJourneyOffers'), hasLength(3));
    expect(find.byKey(const Key('journey-a')), findsOneWidget, reason: 'a failed refresh keeps the list');
  });
}
