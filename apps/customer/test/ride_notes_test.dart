import 'dart:async';

import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_customer/screens/book_screen.dart';
import 'package:concierge_customer/screens/ride_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'customer_test.dart' show start, choose, tapKey, reveal;

Future<FakeApi> open(WidgetTester t, RideDetail d) async {
  t.view.physicalSize = const Size(1170, 6000);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final api = FakeApi(userId: 'c')..details['ride-1'] = d;
  await t.pumpWidget(ApiScope(api: api, child: const MaterialApp(home: RideScreen(rideId: 'ride-1'))));
  await t.pumpAndSettle();
  return api;
}

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;
Color? colour(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).style?.color;
bool enabled(WidgetTester t, String key) => t.widget<ButtonStyleButton>(find.byKey(Key(key))).onPressed != null;

Future<void> write(WidgetTester t, String note) async {
  await t.tap(find.byKey(const Key('change-note')));
  await t.pumpAndSettle();
  await t.enterText(find.byKey(const Key('note-text')), note);
  await t.tap(find.byKey(const Key('save-note')));
  await t.pumpAndSettle();
}

void main() {
  group('booking', () {
    testWidgets('the note goes with the booking, trimmed; changing it keeps the price but not the key', (t) async {
      final api = await start(t);
      await choose(t, 'pickup', 'Yorkville Avenue');
      await choose(t, 'dropoff', 'Toronto Pearson, Terminal 3');
      await reveal(t, find.byKey(const Key('ride-note')));
      expect(find.text('Note for the chauffeur (optional)'), findsOneWidget);
      expect(find.text('Flight number, name for the sign, child seat'), findsOneWidget);
      expect(t.widget<TextField>(find.byKey(const Key('ride-note'))).maxLength, 300);
      await tapKey(t, 'see-price');
      api.bookError = const ApiException('Could not book. Check your connection and try again.');
      await tapKey(t, 'book');
      final first = api.calls.last;
      expect(first, endsWith(' 11300'), reason: 'no note yet');
      await reveal(t, find.byKey(const Key('ride-note')));
      await t.enterText(find.byKey(const Key('ride-note')), '  Flight AC 101. Sign: LANE.  ');
      await t.pumpAndSettle();
      expect(find.byKey(const Key('book-error')), findsNothing, reason: 'the old failure is cleared');
      expect(find.byKey(const Key('book')), findsOneWidget, reason: 'the price still stands');
      await tapKey(t, 'book');
      final second = api.calls.lastWhere((c) => c.startsWith('book '));
      expect(second, endsWith(' 11300 note=Flight AC 101. Sign: LANE.'));
      expect(second.split(' ')[1], isNot(first.split(' ')[1]), reason: 'another booking, another key');
      expect(api.calls.where((c) => c.startsWith('quote')), hasLength(1));
    });

    testWidgets('a note the concierge prepared is shown and sent', (t) async {
      t.view.physicalSize = const Size(1170, 6000);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final api = FakeApi(userId: 'c');
      final draft = BookingDraft(
        pickup: const Place('Yorkville Avenue', '100 Yorkville Ave, Toronto, ON', 43.6708, -79.3935),
        dropoff: const Place('Toronto Pearson, Terminal 3', '6301 Silver Dart Dr', 43.6813, -79.6127),
        note: 'Child seat please',
      );
      await t.pumpWidget(ApiScope(api: api, child: MaterialApp(home: BookScreen(onBooked: () {}, initial: draft))));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byKey(const Key('ride-note'))).controller!.text, 'Child seat please');
      await tapKey(t, 'see-price');
      await tapKey(t, 'book');
      expect(api.calls.firstWhere((c) => c.startsWith('book ')), endsWith('note=Child seat please'));
    });
  });

  group('the ride page', () {
    testWidgets('shows the note and changes it; the chauffeur is said to see it', (t) async {
      final api = await open(t, fakeDetail(note: 'Sign: LANE'));
      expect(find.text('NOTE FOR THE CHAUFFEUR'), findsOneWidget);
      expect(text(t, 'ride-note-text'), 'Sign: LANE');
      expect(find.text('Change the note'), findsOneWidget);
      await t.tap(find.byKey(const Key('change-note')));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byKey(const Key('note-text'))).controller!.text, 'Sign: LANE');
      expect(t.widget<TextField>(find.byKey(const Key('note-text'))).maxLength, 300);
      await t.enterText(find.byKey(const Key('note-text')), '  Flight AC 103.  ');
      await t.tap(find.byKey(const Key('save-note')));
      await t.pumpAndSettle();
      expect(api.calls, contains('setRideNote ride-1|Flight AC 103.'));
      expect(api.calls.where((c) => c == 'rideDetail ride-1'), hasLength(2));
      expect(text(t, 'ride-note-text'), 'Flight AC 103.');
      expect(text(t, 'note-notice'), 'Saved. Your chauffeur sees it.');
      expect(colour(t, 'note-notice'), Palette.ok);
    });

    testWidgets('a blank note removes it; with none, Add a note', (t) async {
      final api = await open(t, fakeDetail(note: 'Sign: LANE'));
      await write(t, '   ');
      expect(api.calls, contains('setRideNote ride-1|'));
      expect(text(t, 'note-notice'), 'Note removed.');
      expect(text(t, 'ride-note-text'), 'No note. Add a flight number, the name for the sign or a child seat.');
      expect(colour(t, 'ride-note-text'), Palette.muted);
      expect(find.text('Add a note'), findsOneWidget);
    });

    testWidgets('the same note again changes nothing; Back sends nothing', (t) async {
      final api = await open(t, fakeDetail(note: 'Sign: LANE'));
      await write(t, 'Sign: LANE');
      expect(text(t, 'note-notice'), 'Nothing changed.');
      await t.tap(find.byKey(const Key('change-note')));
      await t.pumpAndSettle();
      await t.tap(find.text('Back'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('setRideNote')), hasLength(1));
    });

    testWidgets('a note too long is said before anything is sent', (t) async {
      final api = await open(t, fakeDetail());
      await t.tap(find.byKey(const Key('change-note')));
      await t.pumpAndSettle();
      // The field stops at 300; a pasted text that is longer is refused the same way.
      final field = t.widget<TextField>(find.byKey(const Key('note-text')));
      field.controller!.text = 'x' * 301;
      await t.tap(find.byKey(const Key('save-note')));
      await t.pumpAndSettle();
      expect(text(t, 'note-notice'), 'The note can be up to 300 characters.');
      expect(colour(t, 'note-notice'), Palette.danger);
      expect(api.calls.where((c) => c.startsWith('setRideNote')), isEmpty);
    });

    testWidgets('a refusal is said in the database\'s words, and the note stays as it was', (t) async {
      final api = await open(t, fakeDetail(note: 'Sign: LANE'));
      api.nextError = const ApiException('The note can be changed until the ride starts.');
      await write(t, 'Something else');
      expect(text(t, 'note-notice'), 'The note can be changed until the ride starts.');
      expect(colour(t, 'note-notice'), Palette.danger);
      expect(text(t, 'ride-note-text'), 'Sign: LANE');
      expect(api.calls.where((c) => c == 'rideDetail ride-1'), hasLength(1));
      // A later success says so in green.
      await write(t, 'Something else');
      expect(colour(t, 'note-notice'), Palette.ok);
    });

    testWidgets('while it saves, the button waits', (t) async {
      final api = await open(t, fakeDetail());
      final gate = api.noteGate = Completer<void>();
      await t.tap(find.byKey(const Key('change-note')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('note-text')), 'Child seat');
      await t.tap(find.byKey(const Key('save-note')));
      await t.pumpAndSettle();
      expect(find.text('Saving…'), findsOneWidget);
      expect(enabled(t, 'change-note'), isFalse);
      gate.complete();
      await t.pumpAndSettle();
      expect(find.text('Change the note'), findsOneWidget);
      expect(enabled(t, 'change-note'), isTrue);
    });

    testWidgets('once the ride has started the note is shown but cannot be changed', (t) async {
      for (final s in [RideStatus.inProgress, RideStatus.completed, RideStatus.cancelled, RideStatus.noDriver]) {
        await open(t, fakeDetail(status: s, note: 'Sign: LANE'));
        expect(text(t, 'ride-note-text'), 'Sign: LANE', reason: s.db);
        expect(find.byKey(const Key('change-note')), findsNothing, reason: s.db);
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a started ride without a note shows nothing about notes', (t) async {
      await open(t, fakeDetail(status: RideStatus.completed));
      expect(find.text('NOTE FOR THE CHAUFFEUR'), findsNothing);
    });

    testWidgets('before it starts, at every stage, the note can be added', (t) async {
      for (final s in [RideStatus.searching, RideStatus.offered, RideStatus.accepted, RideStatus.enRoute, RideStatus.arrived]) {
        await open(t, fakeDetail(status: s));
        expect(find.text('Add a note'), findsOneWidget, reason: s.db);
        await t.pumpWidget(const SizedBox());
      }
    });
  });
}
