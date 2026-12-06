import 'dart:async';

import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_chauffeur/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> start(WidgetTester t, {bool chauffeur = true, List<LostItem> items = const []}) async {
  t.view.physicalSize = const Size(1170, 6000);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final api = FakeApi(userId: 'p')..lostItems = List.of(items);
  if (chauffeur) {
    api
      ..partner = const PartnerStatus(role: 'chauffeur', approvedKinds: {PartnerKind.chauffeur})
      ..chauffeur = const ChauffeurMe('p', 'Sam', true, false);
  }
  await t.pumpWidget(ChauffeurApp(api: api, refreshEvery: null, now: () => DateTime.utc(2026, 12, 5, 20)));
  await t.pumpAndSettle();
  return api;
}

Future<void> openLost(WidgetTester t) async {
  await t.tap(find.byKey(const Key('account-menu')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('menu-lost')));
  await t.pumpAndSettle();
}

Future<void> answer(WidgetTester t, String button, String note) async {
  await t.tap(find.byKey(Key(button)));
  await t.pumpAndSettle();
  await t.enterText(find.byKey(const Key('lost-note')), note);
  await t.tap(find.byKey(const Key('confirm-lost-answer')));
  await t.pumpAndSettle();
}

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;
Finder key(String k) => find.byKey(Key(k));
bool enabled(WidgetTester t, String k) => t.widget<ButtonStyleButton>(key(k)).onPressed != null;

void main() {
  testWidgets('only a chauffeur has Lost property', (t) async {
    await start(t, chauffeur: false);
    await t.tap(key('account-menu'));
    await t.pumpAndSettle();
    expect(key('menu-details'), findsOneWidget);
    expect(key('menu-lost'), findsNothing);
  });

  testWidgets('nothing to look for; a list that cannot load says so and tries again', (t) async {
    final api = await start(t);
    api.nextError = const ApiException('Could not load the lost property.');
    await openLost(t);
    expect(find.text('Could not load the lost property.'), findsOneWidget);
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(text(t, 'no-lost'), 'Nothing to look for. If a customer leaves something in your car, it shows here.');
  });

  testWidgets('a report: first name, the ride, and both answers offered', (t) async {
    await start(t, items: [fakeLost()]);
    await openLost(t);
    expect(text(t, 'lost-ride-lost-1'), 'Avery · Yorkville Avenue → Union Station · Sat, Dec 5 · 1:00 PM ET');
    expect(text(t, 'lost-status-lost-1'), 'Asked the chauffeur');
    expect(find.text('A black umbrella'), findsOneWidget);
    expect(find.textContaining('avery@example.test'), findsNothing);
    expect(find.textContaining('+1416'), findsNothing);
    expect(find.textContaining('Lane'), findsNothing);
    expect(find.text('Found it'), findsOneWidget);
    expect(find.text('Not in the car'), findsOneWidget);
    expect(key('lost-said-lost-1'), findsNothing);
    expect(key('lost-notice'), findsNothing);
  });

  testWidgets('found needs where it is now; then it is sent tidied and shown', (t) async {
    final api = await start(t, items: [fakeLost()]);
    await openLost(t);
    await answer(t, 'found-lost-1', '   ');
    expect(text(t, 'lost-notice'), 'Say where it is now, so the desk can arrange the return.');
    expect(api.calls.where((c) => c.startsWith('answerLostItem')), isEmpty);
    await answer(t, 'found-lost-1', '  In my glovebox  ');
    expect(api.calls, contains('answerLostItem lost-1 true|In my glovebox'));
    expect(text(t, 'lost-notice'), 'Thank you. The desk arranges the return.');
    expect(text(t, 'lost-status-lost-1'), 'Found');
    expect(text(t, 'lost-said-lost-1'), 'You said: In my glovebox');
    expect(find.text('Change where it is'), findsOneWidget);
    await t.tap(key('found-lost-1'));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(key('lost-note')).controller!.text, 'In my glovebox', reason: 'what was said before');
    await t.tap(find.text('Back'));
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('answerLostItem')), hasLength(1), reason: 'Back sends nothing');
  });

  testWidgets('not found needs no note, and is no longer offered once given', (t) async {
    final api = await start(t, items: [fakeLost()]);
    await openLost(t);
    await t.tap(key('not-found-lost-1'));
    await t.pumpAndSettle();
    expect(find.text('Not in the car?'), findsOneWidget);
    await t.tap(key('confirm-lost-answer'));
    await t.pumpAndSettle();
    expect(api.calls, contains('answerLostItem lost-1 false'));
    expect(text(t, 'lost-notice'), 'Thank you. The desk tells the customer.');
    expect(text(t, 'lost-status-lost-1'), 'Not found');
    expect(key('not-found-lost-1'), findsNothing);
    expect(find.text('Found it'), findsOneWidget, reason: 'it can still turn up');
    await answer(t, 'found-lost-1', 'Under the seat');
    expect(api.calls, contains('answerLostItem lost-1 true|Under the seat'));
  });

  testWidgets('a closed report shows the desk\'s note and offers nothing', (t) async {
    await start(t, items: [fakeLost(status: LostStatus.returned, chauffeurNote: 'Glovebox', deskNote: 'Returned.', closed: true)]);
    await openLost(t);
    expect(text(t, 'lost-desk-lost-1'), 'The desk: Returned.');
    expect(text(t, 'lost-said-lost-1'), 'You said: Glovebox');
    expect(key('found-lost-1'), findsNothing);
    expect(key('not-found-lost-1'), findsNothing);
  });

  testWidgets('while sending, both buttons wait; a refusal is said', (t) async {
    final api = await start(t, items: [fakeLost()]);
    await openLost(t);
    api.lostGate = Completer();
    await answer(t, 'found-lost-1', 'Glovebox');
    expect(enabled(t, 'found-lost-1'), isFalse);
    expect(enabled(t, 'not-found-lost-1'), isFalse);
    api.lostGate!.complete();
    await t.pumpAndSettle();
    expect(enabled(t, 'found-lost-1'), isTrue);
    api
      ..lostGate = null
      ..nextError = const ApiException('The desk has closed this report.');
    await answer(t, 'not-found-lost-1', '');
    expect(text(t, 'lost-notice'), 'The desk has closed this report.');
  });
}
