import 'dart:async';

import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_customer/screens/ride_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> open(WidgetTester t, RideDetail d) async {
  t.view.physicalSize = const Size(1170, 6000);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final api = FakeApi(userId: 'c')..details['ride-1'] = d;
  await t.pumpWidget(ApiScope(api: api, child: const MaterialApp(home: RideScreen(rideId: 'ride-1'))));
  await t.pumpAndSettle();
  return api;
}

RideDetail finished({Map<String, Object?>? rating, String? until = '2026-12-12T20:00:00Z'}) =>
    fakeDetail(status: RideStatus.completed, rating: rating, rateUntil: rating == null ? until : null);

bool enabled(WidgetTester t, String key) => t.widget<ButtonStyleButton>(find.byKey(Key(key))).onPressed != null;
String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

void main() {
  testWidgets('a finished ride asks how it was, until when, and that the chauffeur never sees who said what', (t) async {
    await open(t, finished());
    expect(find.text('HOW WAS YOUR RIDE?'), findsOneWidget);
    expect(text(t, 'rate-until'),
        'You can rate it until Sat, Dec 12 · 3:00 PM ET. The desk reads every rating; your chauffeur sees only an '
        'overall average, never who said what. A rating cannot be changed once sent.');
    expect(enabled(t, 'rate-send'), isFalse, reason: 'no star chosen yet');
    expect(find.byKey(const Key('rate-label')), findsNothing);
    await t.tap(find.byKey(const Key('rate-star-4')));
    await t.pump();
    expect(text(t, 'rate-label'), 'Very good');
    expect(find.byIcon(Icons.star), findsNWidgets(4));
    expect(enabled(t, 'rate-send'), isTrue);
    await t.tap(find.byKey(const Key('rate-star-2')));
    await t.pump();
    expect(text(t, 'rate-label'), 'Below what we promise');
    expect(find.byIcon(Icons.star), findsNWidgets(2));
  });

  testWidgets('sending: stars and the tidied comment; then the rating is shown and cannot be changed', (t) async {
    final api = await open(t, finished());
    await t.tap(find.byKey(const Key('rate-star-5')));
    await t.pump();
    await t.enterText(find.byKey(const Key('rate-comment')), '  Spotless car, on time.  ');
    await t.tap(find.byKey(const Key('rate-send')));
    await t.pumpAndSettle();
    expect(api.calls, contains('rateRide ride-1 5|Spotless car, on time.'));
    expect(api.calls.where((c) => c == 'rideDetail ride-1'), hasLength(2));
    expect(find.text('YOUR RATING'), findsOneWidget);
    expect(text(t, 'rated-comment'), '“Spotless car, on time.”');
    expect(text(t, 'rate-label'), 'Excellent');
    expect(find.byKey(const Key('rate-send')), findsNothing);
    expect(find.byKey(const Key('rate-star-1')), findsNothing);
  });

  testWidgets('a blank comment is not sent', (t) async {
    final api = await open(t, finished());
    await t.tap(find.byKey(const Key('rate-star-3')));
    await t.pump();
    await t.enterText(find.byKey(const Key('rate-comment')), '   ');
    await t.tap(find.byKey(const Key('rate-send')));
    await t.pumpAndSettle();
    expect(api.calls, contains('rateRide ride-1 3'));
    expect(find.byKey(const Key('rated-comment')), findsNothing);
  });

  testWidgets('too long a comment is said before anything is sent', (t) async {
    final api = await open(t, finished());
    await t.tap(find.byKey(const Key('rate-star-3')));
    await t.pump();
    // The field stops at 500; the check is the same as the database's whatever reaches it.
    final field = t.widget<TextField>(find.byKey(const Key('rate-comment')));
    expect(field.maxLength, 500);
    field.controller!.text = 'x' * 501;
    await t.tap(find.byKey(const Key('rate-send')));
    await t.pumpAndSettle();
    expect(text(t, 'rate-error'), 'The comment can be up to 500 characters.');
    expect(api.calls.where((c) => c.startsWith('rateRide')), isEmpty);
    await t.tap(find.byKey(const Key('rate-star-4')));
    await t.pump();
    expect(find.byKey(const Key('rate-error')), findsNothing, reason: 'choosing again clears it');
  });

  testWidgets('a refusal is said and the ride read again', (t) async {
    final api = await open(t, finished());
    api.nextError = const ApiException('A ride can be rated for 7 days after it ends.');
    await t.tap(find.byKey(const Key('rate-star-4')));
    await t.pump();
    await t.tap(find.byKey(const Key('rate-send')));
    await t.pumpAndSettle();
    expect(text(t, 'rate-error'), 'A ride can be rated for 7 days after it ends.');
    expect(api.calls.where((c) => c == 'rideDetail ride-1'), hasLength(2));
    expect(enabled(t, 'rate-send'), isTrue, reason: 'ready to try again');
  });

  testWidgets('a second tap while sending does nothing', (t) async {
    final api = await open(t, finished());
    api.ratingGate = Completer<void>();
    await t.tap(find.byKey(const Key('rate-star-4')));
    await t.pump();
    await t.tap(find.byKey(const Key('rate-send')));
    await t.pump();
    expect(find.text('Sending…'), findsOneWidget);
    expect(enabled(t, 'rate-send'), isFalse);
    expect(t.widget<IconButton>(find.byKey(const Key('rate-star-1'))).onPressed, isNull);
    expect(t.widget<TextField>(find.byKey(const Key('rate-comment'))).enabled, isFalse);
    await t.tap(find.byKey(const Key('rate-send')), warnIfMissed: false);
    api.ratingGate!.complete();
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('rateRide')), hasLength(1));
  });

  testWidgets('rated earlier: shown; too late, not finished, or cancelled: nothing to rate', (t) async {
    await open(t, finished(rating: {'stars': 2, 'rated_at': '2026-12-05T10:00:00Z'}));
    expect(find.text('YOUR RATING'), findsOneWidget);
    expect(find.byIcon(Icons.star), findsNWidgets(2));
    expect(find.byKey(const Key('rated-comment')), findsNothing);
    for (final d in [finished(until: null), fakeDetail(status: RideStatus.enRoute), fakeDetail(status: RideStatus.cancelled)]) {
      await t.pumpWidget(const SizedBox());
      await open(t, d);
      expect(find.text('HOW WAS YOUR RIDE?'), findsNothing);
      expect(find.text('YOUR RATING'), findsNothing);
    }
  });
}
