import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_chauffeur/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> start(WidgetTester t, {bool chauffeur = true, RatingSummary? summary}) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final api = FakeApi(userId: 'p');
  if (chauffeur) {
    api
      ..partner = const PartnerStatus(role: 'chauffeur', approvedKinds: {PartnerKind.chauffeur})
      ..chauffeur = const ChauffeurMe('p', 'Sam', true, false);
  }
  if (summary != null) api.ratingSummary = summary;
  await t.pumpWidget(ChauffeurApp(api: api, refreshEvery: null, now: () => DateTime.utc(2026, 12, 5, 20)));
  await t.pumpAndSettle();
  return api;
}

Future<void> openRatings(WidgetTester t) async {
  await t.tap(find.byKey(const Key('account-menu')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('menu-ratings')));
  await t.pumpAndSettle();
}

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

void main() {
  testWidgets('only a chauffeur has Your ratings', (t) async {
    await start(t, chauffeur: false);
    await t.tap(find.byKey(const Key('account-menu')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('menu-details')), findsOneWidget);
    expect(find.byKey(const Key('menu-ratings')), findsNothing);
  });

  testWidgets('too few ratings: only how many, and why', (t) async {
    final api = await start(t, summary: const RatingSummary(count: 3, floor: 5));
    await openRatings(t);
    expect(api.calls, contains('myRatingSummary'));
    expect(text(t, 'rating-sentence'),
        '3 of 5 ratings so far. Your average shows once there are 5, so no customer can be recognised.');
    expect(find.byKey(const Key('rating-average')), findsNothing);
    expect(find.byKey(const Key('rating-stars-5')), findsNothing);
  });

  testWidgets('enough ratings: the average and how they spread, nothing per ride', (t) async {
    await start(t, summary: const RatingSummary(count: 12, floor: 5, average: 4.6, stars: [0, 0, 1, 3, 8], last90Days: 9));
    await openRatings(t);
    expect(text(t, 'rating-average'), '4.6');
    expect(text(t, 'rating-sentence'), '4.6 out of 5 from 12 ratings (9 in the last 90 days).');
    expect([for (var i = 1; i <= 5; i++) text(t, 'rating-stars-$i')], ['0', '0', '1', '3', '8']);
    final bars = t.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).map((b) => b.value).toList();
    expect(bars, [8 / 12, 3 / 12, 1 / 12, 0, 0], reason: 'five stars first');
  });

  testWidgets('an average with a spread that cannot be trusted: the average, no bars', (t) async {
    await start(t, summary: const RatingSummary(count: 7, floor: 5, average: 4.1));
    await openRatings(t);
    expect(text(t, 'rating-average'), '4.1');
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('ratings that cannot be read: said, with Try again', (t) async {
    final api = await start(t, summary: const RatingSummary(count: 0, floor: 5));
    api.nextError = const ApiException('Could not load your ratings. Check your connection and try again.');
    await openRatings(t);
    expect(find.text('Could not load your ratings. Check your connection and try again.'), findsOneWidget);
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(text(t, 'rating-sentence'), 'No ratings yet. Customers can rate a ride for 7 days after it ends.');
    expect(api.calls.where((c) => c == 'myRatingSummary'), hasLength(2));
  });
}
