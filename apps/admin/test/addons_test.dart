import 'package:concierge_admin/app.dart';
import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> open(WidgetTester t, FakeApi api) async {
  t.view.physicalSize = const Size(1400, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AdminApp(api: api, openUrl: (_) async {}));
  await t.pumpAndSettle();
  await t.tap(find.text('Add-ons'));
  await t.pumpAndSettle();
  return api;
}

FakeApi desk() => FakeApi(userId: 'a', role: 'admin');

Future<void> tapKey(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> answer(WidgetTester t, String text) async {
  await t.enterText(find.byKey(const Key('review-note')), text);
  await t.tap(find.byKey(const Key('confirm-note')));
  await t.pumpAndSettle();
}

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

String snack() =>
    (find.descendant(of: find.byType(SnackBar), matching: find.byType(Text)).evaluate().single.widget as Text).data!;

void main() {
  group('requests', () {
    testWidgets('the open ones by default: what, when, where, for whom, by whom and how it stands', (t) async {
      final api = desk()
        ..deskAddonRows.addAll([
          fakeAddonRow(id: 'a', customer: 'Avery', note: 'Two of us.'),
          fakeAddonRow(id: 'b', status: 'completed', customer: 'Jamie'),
        ]);
      await open(t, api);
      expect(api.calls, containsAll(['adminAddons true', 'adminOffers']));
      expect(find.text('Arrival portraits · CA\$339.00'), findsOneWidget);
      expect(find.text('Mon, Dec 7 · 7:40 PM to 8:40 PM ET · Pearson T3 · 6301 Silver Dart Dr'), findsOneWidget);
      expect(find.text('For Avery Lane · avery@example.com · by Pike Studio · studio@example.com'), findsOneWidget);
      expect(find.text('Note: Two of us.'), findsOneWidget);
      expect(text(t, 'addon-status-a'), 'Waiting for the partner · answer due Sun, Dec 6 · 3:00 PM ET · ride confirmed');
      expect(find.byKey(const Key('addon-b')), findsNothing);
      await t.tap(find.byKey(const Key('addons-all')));
      await t.pumpAndSettle();
      expect(api.calls, contains('adminAddons false'));
      expect(text(t, 'addon-status-b'), 'Done · ride confirmed');
      expect(find.byKey(const Key('cancel-addon-b')), findsNothing, reason: 'nothing to cancel once done');
    });

    testWidgets('cancelling asks why; going back sends nothing; a blank reason is refused in the database\'s words',
        (t) async {
      final api = desk()..deskAddonRows.add(fakeAddonRow(id: 'a', status: 'accepted', customer: 'Avery'));
      await open(t, api);
      expect(text(t, 'addon-status-a'), 'Confirmed · ride confirmed', reason: 'booked: no answer is due');
      await tapKey(t, 'cancel-addon-a');
      await t.tap(find.text('Cancel').last);
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('cancelAddon')), isEmpty);
      await tapKey(t, 'cancel-addon-a');
      await answer(t, ' ');
      expect(snack(), 'Say why, so the customer knows.');
      await tapKey(t, 'cancel-addon-a');
      await answer(t, 'The customer called the desk.');
      expect(api.calls, contains('cancelAddon a The customer called the desk.'));
      expect(snack(), 'Cancelled. The customer and the partner see why.');
      expect(find.byKey(const Key('addon-a')), findsNothing, reason: 'read again: no longer open');
      expect(find.text('No add-ons are waiting or booked.'), findsOneWidget);
    });
  });

  group('offers', () {
    testWidgets('every partner\'s offers, with who, what, and whether customers see it', (t) async {
      final api = desk()
        ..deskOfferRows.addAll([
          fakeOfferRow(provider: 'Pike Studio', openRequests: 2),
          fakeOfferRow(id: 'chef', category: 'chef', title: 'Dinner', provider: 'Casey Moreau',
              missing: ['Food handler certificate']),
        ]);
      await open(t, api);
      expect(find.text('Arrival portraits · Pike Studio · studio@example.com'), findsOneWidget);
      expect(find.text('Photo and video · CA\$300.00 + tax · 1 h · At the drop-off · 1 day\'s notice'), findsOneWidget);
      expect(text(t, 'offer-standing-offer-1'), 'Shown to customers. · 2 open requests');
      expect(text(t, 'offer-standing-chef'), 'Not shown yet: Food handler certificate needed.');
    });

    testWidgets('hiding needs a note the partner sees; showing again clears it', (t) async {
      final api = desk()..deskOfferRows.add(fakeOfferRow(provider: 'Pike Studio', openRequests: 1));
      await open(t, api);
      await tapKey(t, 'hide-offer-offer-1');
      await t.tap(find.text('Cancel').last);
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('adminHideOffer')), isEmpty);
      await tapKey(t, 'hide-offer-offer-1');
      await answer(t, 'no');
      expect(snack(), 'Say why, so the partner knows.');
      await tapKey(t, 'hide-offer-offer-1');
      await answer(t, 'Add photos of your work first.');
      expect(api.calls, contains('adminHideOffer offer-1 true Add photos of your work first.'));
      expect(snack(), 'Hidden. Requests already made stand.');
      expect(text(t, 'offer-standing-offer-1'), 'Hidden by the desk: Add photos of your work first. · 1 open request');
      await tapKey(t, 'show-offer-offer-1');
      expect(api.calls, contains('adminHideOffer offer-1 false'));
      expect(snack(), 'Shown to customers again.');
      expect(text(t, 'offer-standing-offer-1'), 'Shown to customers. · 1 open request');
    });

    testWidgets('none yet', (t) async {
      await open(t, desk());
      expect(find.text('No partner has made an offer yet.'), findsOneWidget);
      expect(find.text('No add-ons are waiting or booked.'), findsOneWidget);
    });
  });
}
