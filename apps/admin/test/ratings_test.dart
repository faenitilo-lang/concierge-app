import 'package:concierge_admin/app.dart';
import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DeskRating rating(String id, int stars, {String? comment, String? customer = 'Avery Lane', String? chauffeur = 'Sam Ortiz',
        bool followed = false}) =>
    DeskRating(
      rideId: id,
      stars: stars,
      ratedAt: DateTime.utc(2026, 12, 5, 15),
      pickupAt: DateTime.utc(2026, 12, 4, 23),
      pickup: 'Yorkville Avenue',
      dropoff: 'Union Station',
      category: Category.blackSuv,
      comment: comment,
      customerName: customer,
      chauffeurName: chauffeur,
      followedUpAt: followed ? DateTime.utc(2026, 12, 5, 16) : null,
      followUpNote: followed ? 'Called Avery.' : null,
    );

Future<FakeApi> open(WidgetTester t, FakeApi api) async {
  t.view.physicalSize = const Size(1400, 1400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AdminApp(api: api, openUrl: (_) async {}));
  await t.pumpAndSettle();
  await t.tap(find.text('Ratings'));
  await t.pumpAndSettle();
  return api;
}

FakeApi desk() => FakeApi(userId: 'a', role: 'admin')
  ..deskRatings = [
    rating('r1', 2, comment: 'The car smelled of smoke.'),
    rating('r2', 5, comment: 'Wonderful.'),
    rating('r3', 3, customer: null, chauffeur: null),
    rating('r4', 1, followed: true),
  ]
  ..standings = [const ChauffeurStanding('Sam Ortiz', 5, 4.2, 1), const ChauffeurStanding('Robin Hale', 1, 5, 0)];

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

void main() {
  testWidgets('first the low ratings nobody followed up, with who and what; then each chauffeur', (t) async {
    final api = await open(t, desk());
    expect(api.calls, contains('adminRatings true'));
    expect(find.byKey(const Key('rating-r1')), findsOneWidget);
    expect(find.byKey(const Key('rating-r3')), findsOneWidget);
    expect(find.byKey(const Key('rating-r2')), findsNothing);
    expect(find.byKey(const Key('rating-r4')), findsNothing);
    expect(text(t, 'rating-people-r1'), 'Customer: Avery Lane · Chauffeur: Sam Ortiz');
    expect(text(t, 'rating-people-r3'), 'Customer: account closed · Chauffeur: no longer a chauffeur');
    expect(text(t, 'rating-comment-r1'), '“The car smelled of smoke.”');
    expect(find.byKey(const Key('rating-comment-r3')), findsNothing);
    expect(find.text('Yorkville Avenue → Union Station · ${Category.blackSuv.label} · Fri, Dec 4 · 6:00 PM ET'),
        findsNWidgets(2));
    expect(find.text('Below what we promise'), findsOneWidget);
    Color? starColour(String id) => t.widget<Icon>(find.descendant(of: find.byKey(Key('rating-$id')),
        matching: find.byIcon(Icons.star)).first).color;
    expect(starColour('r1'), Palette.danger, reason: 'a low rating stands out');
    expect(text(t, 'standing-Sam Ortiz'), 'Sam Ortiz: 4.2 from 5 ratings · 1 of 3 stars or fewer');
    expect(text(t, 'standing-Robin Hale'), 'Robin Hale: 5.0 from 1 rating · 0 of 3 stars or fewer');
  });

  testWidgets('All: every rating; a good one has nothing to follow up, a followed-up one says what was done', (t) async {
    final api = await open(t, desk());
    await t.tap(find.byKey(const Key('ratings-all')));
    await t.pumpAndSettle();
    expect(api.calls, contains('adminRatings false'));
    expect(find.byKey(const Key('rating-r2')), findsOneWidget);
    expect(find.byKey(const Key('follow-up-r2')), findsNothing);
    expect(text(t, 'rating-followed-r4'), 'Followed up Sat, Dec 5 · 11:00 AM ET: Called Avery.');
    expect(find.byKey(const Key('follow-up-r4')), findsNothing);
    expect(find.byKey(const Key('follow-up-r1')), findsOneWidget);
  });

  testWidgets('following up asks what was done, saves it, and the list is read again', (t) async {
    final api = await open(t, desk());
    await t.tap(find.byKey(const Key('follow-up-r1')));
    await t.pumpAndSettle();
    expect(find.text('Follow up: 2 stars'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('followUpRating')), isEmpty);
    await t.tap(find.byKey(const Key('follow-up-r1')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('review-note')), '  Called Avery; the car was cleaned.  ');
    await t.tap(find.byKey(const Key('confirm-note')));
    await t.pumpAndSettle();
    expect(api.calls, contains('followUpRating r1|Called Avery; the car was cleaned.'));
    expect(api.calls.where((c) => c == 'adminRatings true'), hasLength(2));
    expect(find.text('Saved.'), findsOneWidget);
    expect(find.byKey(const Key('rating-r1')), findsNothing, reason: 'no longer waiting');
  });

  testWidgets('a refused or already-done follow-up is said', (t) async {
    final api = await open(t, desk());
    await t.tap(find.byKey(const Key('follow-up-r1')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('review-note')), 'ok');
    await t.tap(find.byKey(const Key('confirm-note')));
    await t.pumpAndSettle();
    expect(text(t, 'action-error'), 'Say what was done.');
    // Another desk followed it up meanwhile.
    api.deskRatings[0] = rating('r1', 2, followed: true);
    await t.tap(find.byKey(const Key('follow-up-r1')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('review-note')), 'Called.');
    await t.tap(find.byKey(const Key('confirm-note')));
    await t.pumpAndSettle();
    expect(text(t, 'action-error'), 'Someone already followed this up.');
    expect(find.byKey(const Key('rating-r1')), findsNothing, reason: 'read again');
  });

  testWidgets('a short window: the rail scrolls, so every page can be reached', (t) async {
    t.view.physicalSize = const Size(1400, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(AdminApp(api: desk(), openUrl: (_) async {}));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull, reason: 'nothing overflows');
    await t.scrollUntilVisible(find.text('Ratings'), 200, scrollable: find.descendant(
        of: find.byKey(const Key('desk-rail')), matching: find.byType(Scrollable)));
    await t.tap(find.text('Ratings'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('rating-r1')), findsOneWidget);
  });

  testWidgets('nothing waiting, nobody rated', (t) async {
    await open(t, FakeApi(userId: 'a', role: 'admin'));
    expect(text(t, 'no-ratings'), 'No low ratings waiting.');
    expect(find.text('Nobody rated yet.'), findsOneWidget);
    await t.tap(find.byKey(const Key('ratings-all')));
    await t.pumpAndSettle();
    expect(text(t, 'no-ratings'), 'No ratings yet.');
  });
}
