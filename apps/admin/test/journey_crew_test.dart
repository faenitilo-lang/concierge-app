import 'dart:async';

import 'package:concierge_admin/app.dart';
import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> open(WidgetTester t, FakeApi api, {DateTime Function()? now}) async {
  t.view.physicalSize = const Size(1400, 1400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AdminApp(api: api, openUrl: (_) async {}, now: now));
  await t.pumpAndSettle();
  await t.tap(find.text('Journeys'));
  await t.pumpAndSettle();
  return api;
}

Map<String, Object?> car(String plate) => {'make': 'GMC', 'model': 'Yukon', 'colour': 'Black', 'plate': plate};

Journey booked({List<Map<String, Object?>> crew = const [], JourneyStatus status = JourneyStatus.booked}) =>
    fakeJourney(status: status, quotes: [fakeJourneyQuote(status: 'accepted')], acceptedQuoteId: 'q1', chauffeurs: crew);

FakeApi desk(Journey j) => FakeApi(userId: 'a', role: 'admin')
  ..journeys.add(j)
  ..journeyCandidateRows = [
    {'chauffeur_id': 'c1', 'display_name': 'Sam Ortiz', 'vehicle': car('JRNY01'), 'available': true},
    {'chauffeur_id': 'c2', 'display_name': 'Robin Hale', 'vehicle': car('JRNY02'), 'pending': true},
    {'chauffeur_id': 'c3', 'display_name': 'Lee Park', 'vehicle': car('JRNY03'), 'declined': true},
  ];

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

Future<void> tapKey(WidgetTester t, String key) async {
  await t.ensureVisible(find.byKey(Key(key)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('a booked journey says who drives it and how many cars are still to give', (t) async {
    await open(t, desk(booked(crew: [
      {'id': 'd1', 'name': 'Sam Ortiz', 'status': 'accepted', 'car': car('JRNY01')},
      {'id': 'd2', 'name': 'Lee Park', 'status': 'declined', 'decline_reason': 'Away that weekend.', 'car': car('JRNY03')},
    ])));
    expect(text(t, 'crew-count-j1'), 'Chauffeurs · 1 of 2 cars given');
    expect(text(t, 'crew-text-d1'), 'Sam Ortiz · Black GMC Yukon · JRNY01 · Accepted');
    expect(text(t, 'crew-text-d2'), 'Lee Park · Black GMC Yukon · JRNY03 · Declined: Away that weekend.');
    expect(find.byKey(const Key('take-back-d1')), findsOneWidget);
    expect(find.byKey(const Key('take-back-d2')), findsNothing, reason: 'a declined chauffeur holds nothing');
    expect(find.byKey(const Key('choose-crew-j1')), findsOneWidget);
  });

  testWidgets('nobody asked yet; a request being quoted has no chauffeur section', (t) async {
    await open(t, desk(booked()));
    expect(text(t, 'crew-count-j1'), 'Chauffeurs · 0 of 2 cars given');
    expect(find.text('Nobody asked yet.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await open(t, desk(fakeJourney()));
    expect(find.byKey(const Key('crew-count-j1')), findsNothing);
    expect(find.byKey(const Key('choose-crew-j1')), findsNothing);
  });

  testWidgets('every car given: no Choose, and the desk is told how to change it', (t) async {
    await open(t, desk(booked(crew: [
      {'id': 'd1', 'name': 'Sam Ortiz', 'status': 'accepted', 'car': car('JRNY01')},
      {'id': 'd2', 'name': 'Robin Hale', 'status': 'offered', 'car': car('JRNY02')},
    ])));
    expect(text(t, 'crew-count-j1'), 'Chauffeurs · 2 of 2 cars given');
    expect(text(t, 'crew-text-d2'), 'Robin Hale · Black GMC Yukon · JRNY02 · Asked, no answer yet');
    expect(find.byKey(const Key('choose-crew-j1')), findsNothing);
    expect(find.text('Every car has a chauffeur. Take one back to give it to someone else.'), findsOneWidget);
    expect(find.byKey(const Key('take-back-d2')), findsOneWidget);
  });

  testWidgets('once started or completed: who drove it, and nothing to change', (t) async {
    final j = booked(crew: [{'id': 'd1', 'name': 'Sam Ortiz', 'status': 'accepted', 'car': car('JRNY01')}]);
    await open(t, desk(j), now: () => j.startsAt);
    expect(text(t, 'crew-text-d1'), 'Sam Ortiz · Black GMC Yukon · JRNY01 · Accepted');
    expect(find.byKey(const Key('take-back-d1')), findsNothing);
    expect(find.byKey(const Key('choose-crew-j1')), findsNothing);
    await t.pumpWidget(const SizedBox());
    await open(t, desk(booked(status: JourneyStatus.completed,
        crew: [{'id': 'd1', 'name': 'Sam Ortiz', 'status': 'accepted', 'car': car('JRNY01')}])));
    expect(find.byKey(const Key('crew-text-d1')), findsOneWidget);
    expect(find.byKey(const Key('take-back-d1')), findsNothing);
    expect(find.byKey(const Key('choose-crew-j1')), findsNothing);
  });

  testWidgets('choosing: only those the database allows, with what matters; asking reads the journey again',
      (t) async {
    final api = await open(t, desk(booked()));
    await tapKey(t, 'choose-crew-j1');
    expect(api.calls, contains('journeyCandidates j1'));
    expect(find.text('Wedding · Yorkville Avenue → Casa Loma'), findsOneWidget);
    expect(find.textContaining('2 of 2 cars still to give'), findsOneWidget);
    expect(find.text('Black GMC Yukon · JRNY01 · works then'), findsOneWidget);
    expect(find.text('Black GMC Yukon · JRNY02 · has it now'), findsOneWidget);
    expect(find.text('Black GMC Yukon · JRNY03 · declined earlier'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('ask-c2'))).onPressed, isNull);
    expect(find.descendant(of: find.byKey(const Key('ask-c2')), matching: find.text('Has it')), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('ask-c3'))).onPressed, isNotNull,
        reason: 'asking again after a decline is the desk\'s call');
    final reads = api.calls.where((c) => c.startsWith('adminJourneys')).length;
    await t.tap(find.byKey(const Key('ask-c1')));
    await t.pumpAndSettle();
    expect(api.calls, contains('offerJourney j1 c1'));
    expect(text(t, 'journey-offered'), 'Asked Sam Ortiz. They answer in their Partner app.');
    expect(api.calls.where((c) => c.startsWith('adminJourneys')).length, reads + 1);
    expect(find.text('Choose a chauffeur'), findsOneWidget, reason: 'back on the journey card');
  });

  testWidgets('asking someone who already has it says so', (t) async {
    final api = desk(booked());
    api.journeyCandidateRows[0]['pending'] = false;
    await open(t, api);
    await tapKey(t, 'choose-crew-j1');
    api.journeyCandidateRows[0]['pending'] = true; // another desk asked meanwhile
    await t.tap(find.byKey(const Key('ask-c1')));
    await t.pumpAndSettle();
    expect(text(t, 'journey-offered'), 'Sam Ortiz already has this journey.');
  });

  testWidgets('a refusal stays on the list, said, and the list is read again', (t) async {
    final api = await open(t, desk(booked()));
    await tapKey(t, 'choose-crew-j1');
    api.nextError = const ApiException('That chauffeur cannot take this journey.');
    await t.tap(find.byKey(const Key('ask-c1')));
    await t.pumpAndSettle();
    expect(text(t, 'journey-offer-error'), 'That chauffeur cannot take this journey.');
    expect(api.calls.where((c) => c == 'journeyCandidates j1'), hasLength(2));
    expect(find.byKey(const Key('ask-c1')), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const Key('ask-c1'))).onPressed, isNotNull);
  });

  testWidgets('nobody can take it: said', (t) async {
    final api = desk(booked())..journeyCandidateRows = [];
    await open(t, api);
    await tapKey(t, 'choose-crew-j1');
    expect(find.byKey(const Key('no-journey-candidates')), findsOneWidget);
  });

  testWidgets('a second tap while asking does nothing', (t) async {
    final api = await open(t, desk(booked()));
    await tapKey(t, 'choose-crew-j1');
    api.journeyGate = Completer<void>();
    await t.tap(find.byKey(const Key('ask-c1')));
    await t.pump();
    await t.tap(find.byKey(const Key('ask-c1')), warnIfMissed: false);
    await t.tap(find.byKey(const Key('ask-c3')), warnIfMissed: false);
    api.journeyGate!.complete();
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('offerJourney')), ['offerJourney j1 c1']);
  });

  testWidgets('taking a journey back asks why, for the chauffeur; Cancel and a blank reason send nothing', (t) async {
    final api = await open(t, desk(booked(crew: [
      {'id': 'd1', 'name': 'Sam Ortiz', 'status': 'accepted', 'car': car('JRNY01')},
    ])));
    await tapKey(t, 'take-back-d1');
    expect(find.text('Take the journey back from Sam Ortiz'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    await tapKey(t, 'take-back-d1');
    await t.enterText(find.byKey(const Key('review-note')), '   ');
    await t.tap(find.byKey(const Key('confirm-note')));
    await t.pumpAndSettle();
    expect(text(t, 'action-error'), 'Say why, for the chauffeur.');
    expect(api.calls.where((c) => c.startsWith('withdrawJourneyDriver')), isEmpty);
    final reads = api.calls.where((c) => c.startsWith('adminJourneys')).length;
    await tapKey(t, 'take-back-d1');
    await t.enterText(find.byKey(const Key('review-note')), '  The customer asked for another chauffeur.  ');
    await t.tap(find.byKey(const Key('confirm-note')));
    await t.pumpAndSettle();
    expect(api.calls, contains('withdrawJourneyDriver d1|The customer asked for another chauffeur.'));
    expect(find.text('Taken back. Sam Ortiz is told why.'), findsOneWidget);
    expect(api.calls.where((c) => c.startsWith('adminJourneys')).length, reads + 1);
  });

  testWidgets('a refused take-back is said', (t) async {
    final api = await open(t, desk(booked(crew: [
      {'id': 'd1', 'name': 'Sam Ortiz', 'status': 'offered', 'car': car('JRNY01')},
    ])));
    await tapKey(t, 'take-back-d1');
    api.nextError = const ApiException('This journey has already started.');
    await t.enterText(find.byKey(const Key('review-note')), 'Changed.');
    await t.tap(find.byKey(const Key('confirm-note')));
    await t.pumpAndSettle();
    expect(text(t, 'action-error'), 'This journey has already started.');
  });
}
