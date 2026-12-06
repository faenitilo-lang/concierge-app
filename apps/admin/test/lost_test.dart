import 'package:concierge_admin/app.dart';
import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> open(WidgetTester t, FakeApi api) async {
  t.view.physicalSize = const Size(1400, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AdminApp(api: api, openUrl: (_) async {}));
  await t.pumpAndSettle();
  await t.tap(find.text('Lost property'));
  await t.pumpAndSettle();
  return api;
}

FakeApi desk() => FakeApi(userId: 'a', role: 'admin')
  ..lostItems = [
    fakeLost(),
    fakeLost(id: 'lost-2', description: 'Reading glasses', status: LostStatus.found, chauffeurNote: 'In my glovebox'),
    fakeLost(id: 'lost-3', description: 'A scarf', status: LostStatus.returned, deskNote: 'Left at the hotel.', closed: true),
  ];

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;
Finder key(String k) => find.byKey(Key(k));

Future<void> close(WidgetTester t, String button, String note) async {
  await t.tap(key(button));
  await t.pumpAndSettle();
  await t.enterText(key('review-note'), note);
  await t.tap(key('confirm-note'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('open reports with how to reach both people; closed ones under the last 90 days', (t) async {
    final api = await open(t, desk());
    expect(api.calls, contains('adminLostItems true'));
    expect(key('lost-lost-3'), findsNothing);
    expect(text(t, 'lost-customer-lost-1'), 'Customer: Avery Lane · +14165550100 · avery@example.test');
    expect(text(t, 'lost-chauffeur-lost-1'), 'Chauffeur: Sam · +14165550111');
    expect(text(t, 'lost-status-lost-1'), 'Asked the chauffeur');
    expect(text(t, 'lost-said-lost-2'), 'The chauffeur: In my glovebox');
    expect(key('returned-lost-1'), findsNothing, reason: 'not found yet');
    expect(key('returned-lost-2'), findsOneWidget);
    expect(key('close-lost-1'), findsOneWidget);
    await t.tap(key('lost-all'));
    await t.pumpAndSettle();
    expect(api.calls, contains('adminLostItems false'));
    expect(text(t, 'lost-desk-lost-3'), 'Closed Sun, Dec 6 · 4:00 AM ET: Left at the hotel.');
    expect(key('close-lost-3'), findsNothing);
    expect(key('returned-lost-3'), findsNothing);
  });

  testWidgets('nothing open; nothing in 90 days; a list that cannot load', (t) async {
    final api = FakeApi(userId: 'a', role: 'admin');
    await open(t, api);
    expect(text(t, 'no-lost'), 'Nothing open.');
    await t.tap(key('lost-all'));
    await t.pumpAndSettle();
    expect(text(t, 'no-lost'), 'Nothing reported in the last 90 days.');
    api.nextError = const ApiException('Could not load the lost property. Try again.');
    await t.tap(key('lost-open'));
    await t.pumpAndSettle();
    expect(find.text('Could not load the lost property. Try again.'), findsOneWidget);
  });

  testWidgets('a person who closed their account, or a chauffeur who left', (t) async {
    final api = FakeApi(userId: 'a', role: 'admin')
      ..lostItems = [
        LostItem(id: 'x', rideId: 'r', description: 'A hat', status: LostStatus.reported,
            reportedAt: DateTime.utc(2026, 12, 5), pickupAt: DateTime.utc(2026, 12, 4), pickup: 'Yorkville Avenue'),
      ];
    await open(t, api);
    expect(text(t, 'lost-customer-x'), 'Customer: account closed');
    expect(text(t, 'lost-chauffeur-x'), 'Chauffeur: no longer a chauffeur');
  });

  testWidgets('marking returned: a note for the customer is needed, then it leaves the open list', (t) async {
    final api = await open(t, desk());
    await t.tap(key('returned-lost-2'));
    await t.pumpAndSettle();
    expect(find.text('Returned: Reading glasses'), findsOneWidget);
    expect(find.text('Mark returned'), findsNWidgets(2), reason: 'the button behind and the dialog');
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    await close(t, 'returned-lost-2', ' ok ');
    expect(text(t, 'action-error'), 'Say what happened, for the customer.');
    expect(api.calls.where((c) => c.startsWith('closeLostItem')), isEmpty);
    await close(t, 'returned-lost-2', '  Sam dropped them at your office.  ');
    expect(api.calls, contains('closeLostItem lost-2 true|Sam dropped them at your office.'));
    expect(find.text('Marked returned. The customer sees your note.'), findsOneWidget);
    expect(key('lost-lost-2'), findsNothing);
    expect(find.text('Returned: Reading glasses'), findsNothing);
  });

  testWidgets('closing without return; Cancel sends nothing; a repeat is said', (t) async {
    final api = await open(t, desk());
    await t.tap(key('close-lost-1'));
    await t.pumpAndSettle();
    expect(find.text('Close: A black umbrella'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('closeLostItem')), isEmpty);
    await close(t, 'close-lost-1', 'Not in the car; we looked together.');
    expect(api.calls, contains('closeLostItem lost-1 false|Not in the car; we looked together.'));
    expect(find.text('Closed. The customer sees your note.'), findsOneWidget);
    expect(key('lost-lost-1'), findsNothing);
    api.lostItems[1] = api.lostItems[1].copyWith(closedAt: DateTime.utc(2026, 12, 6), status: LostStatus.closed);
    await close(t, 'close-lost-2', 'Closing again.');
    expect(text(t, 'action-error'), 'Someone already closed this report.');
    expect(key('lost-lost-2'), findsNothing, reason: 'reloaded');
  });

  testWidgets('a refusal from the database is said', (t) async {
    final api = await open(t, desk());
    api.nextError = const ApiException('Only something the chauffeur found can be marked returned.');
    await close(t, 'returned-lost-2', 'Returned to the hotel.');
    expect(text(t, 'action-error'), 'Only something the chauffeur found can be marked returned.');
    expect(key('lost-lost-2'), findsOneWidget);
  });
}
