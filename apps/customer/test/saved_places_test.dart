import 'dart:async';

import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_customer/screens/account_screen.dart';
import 'package:concierge_customer/screens/place_picker.dart';
import 'package:concierge_customer/screens/saved_places_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const elm = Place('12 Elm St', '12 Elm St, Toronto', 43.66, -79.39);
const fairmont = Place('Fairmont Royal York', '100 Front St W, Toronto', 43.646, -79.381);
const casaLoma = Place('Casa Loma', '1 Austin Terrace, Toronto', 43.678, -79.409);

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;
Finder key(String k) => find.byKey(Key(k));

Future<void> tall(WidgetTester t) async {
  t.view.physicalSize = const Size(1170, 6000);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

/// A button that opens the picker and shows what was chosen.
class _Host extends StatefulWidget {
  const _Host();
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  Place? _p;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          TextButton(key: const Key('open-picker'), onPressed: () async {
            final p = await pickPlace(context, 'Pickup');
            setState(() => _p = p);
          }, child: const Text('Pick')),
          Text(_p?.address ?? 'none', key: const Key('picked')),
        ]),
      );
}

Future<FakeApi> picker(WidgetTester t, FakeApi api) async {
  await tall(t);
  await t.pumpWidget(ApiScope(api: api, child: const MaterialApp(home: _Host())));
  await t.tap(key('open-picker'));
  await t.pumpAndSettle();
  return api;
}

Future<FakeApi> screen(WidgetTester t, FakeApi api, {PlacePick? pick}) async {
  await tall(t);
  await t.pumpWidget(ApiScope(api: api,
      child: MaterialApp(home: SavedPlacesScreen(pick: pick ?? (_, _) async => fairmont))));
  await t.pumpAndSettle();
  return api;
}

Future<void> name(WidgetTester t, String n) async {
  await t.enterText(key('place-name'), n);
  await t.tap(key('confirm-place-name'));
  await t.pumpAndSettle();
}

void main() {
  group('the place picker', () {
    testWidgets('saved places first, then recent, then the sample places; choosing one returns it', (t) async {
      final api = await picker(t, FakeApi(userId: 'c')
        ..savedPlaces = [const SavedPlace('s1', 'Home', elm)]
        ..recentPlaces = [casaLoma, elm]);
      expect(api.calls, contains('myPlaces'));
      expect(find.text('SAVED'), findsOneWidget);
      expect(find.text('RECENT'), findsOneWidget);
      expect(find.text('PLACES'), findsOneWidget);
      expect(find.descendant(of: key('saved-place-s1'), matching: find.text('Home')), findsOneWidget);
      expect(find.descendant(of: key('saved-place-s1'), matching: find.text('12 Elm St · 12 Elm St, Toronto')),
          findsOneWidget);
      expect(find.descendant(of: key('recent-place-0'), matching: find.text('1 Austin Terrace, Toronto')), findsOneWidget);
      expect(key('recent-place-1'), findsNothing, reason: 'a saved one is not repeated as recent');
      expect(t.getTopLeft(key('saved-place-s1')).dy, lessThan(t.getTopLeft(key('recent-place-0')).dy));
      expect(t.getTopLeft(key('recent-place-0')).dy, lessThan(t.getTopLeft(find.text('Union Station')).dy));
      await t.tap(key('saved-place-s1'));
      await t.pumpAndSettle();
      expect(text(t, 'picked'), '12 Elm St, Toronto');
      await t.tap(key('open-picker'));
      await t.pumpAndSettle();
      await t.tap(key('recent-place-0'));
      await t.pumpAndSettle();
      expect(text(t, 'picked'), '1 Austin Terrace, Toronto');
    });

    testWidgets('a search narrows saved and recent too', (t) async {
      await picker(t, FakeApi(userId: 'c')
        ..savedPlaces = [const SavedPlace('s1', 'Home', elm), const SavedPlace('s2', 'Hotel', fairmont)]
        ..recentPlaces = [casaLoma]);
      await t.enterText(key('place-search'), 'home');
      await t.pump();
      expect(key('saved-place-s1'), findsOneWidget);
      expect(key('saved-place-s2'), findsNothing);
      expect(find.text('RECENT'), findsNothing);
      await t.enterText(key('place-search'), 'austin');
      await t.pump();
      expect(find.text('SAVED'), findsNothing);
      expect(key('recent-place-0'), findsOneWidget);
      await t.enterText(key('place-search'), 'CASA');
      await t.pump();
      expect(key('recent-place-0'), findsOneWidget, reason: 'by label too');
      await t.enterText(key('place-search'), 'zzz');
      await t.pump();
      expect(find.text('PLACES'), findsNothing);
      expect(find.text('No sample place matches. Try "airport" or "Union".'), findsOneWidget);
    });

    testWidgets('nothing saved: only the sample places', (t) async {
      await picker(t, FakeApi(userId: 'c'));
      expect(find.text('SAVED'), findsNothing);
      expect(find.text('PLACES'), findsNothing);
      expect(find.text('Union Station'), findsOneWidget);
      expect(key('places-error'), findsNothing);
    });

    testWidgets('a failed load says so quietly, and booking still works', (t) async {
      await picker(t, FakeApi(userId: 'c')..nextError = const ApiException('Could not load your places. Try again.'));
      expect(text(t, 'places-error'), 'Your saved places could not be loaded.');
      expect(find.text('Union Station'), findsOneWidget, reason: 'booking still works');
    });
  });

  group('Account > Saved places', () {
    testWidgets('empty; the account page opens it', (t) async {
      await tall(t);
      await t.pumpWidget(ApiScope(api: FakeApi(userId: 'c'), child: const MaterialApp(home: AccountScreen())));
      await t.pumpAndSettle();
      await t.tap(key('open-places'));
      await t.pumpAndSettle();
      expect(text(t, 'no-saved-places'),
          'Nothing saved yet. Save Home, Work or a hotel to pick it first when you book.');
      expect(find.text('Save a place'), findsOneWidget);
      expect(key('places-full'), findsNothing);
    });

    testWidgets('saving a place: pick it, name it (Home chip), and it is listed', (t) async {
      String? title;
      final api = await screen(t, FakeApi(userId: 'c'), pick: (_, s) async {
        title = s;
        return fairmont;
      });
      await t.tap(key('add-place'));
      await t.pumpAndSettle();
      expect(title, 'Place to save');
      expect(find.text('Name Fairmont Royal York'), findsOneWidget);
      await t.tap(key('name-home'));
      await t.pump();
      expect(t.widget<TextField>(key('place-name')).controller!.text, 'Home');
      await t.tap(key('name-work'));
      await t.pump();
      await t.tap(key('confirm-place-name'));
      await t.pumpAndSettle();
      expect(api.calls, contains('savePlace Work|Fairmont Royal York'));
      expect(text(t, 'places-notice'), 'Saved. Work is offered first when you book.');
      expect(find.descendant(of: key('saved-place-1'), matching: find.text('Work')), findsOneWidget);
      expect(find.text('Fairmont Royal York · 100 Front St W, Toronto'), findsOneWidget);
      expect(key('no-saved-places'), findsNothing);
    });

    testWidgets('a name is checked and tidied; Back or no place sends nothing', (t) async {
      Place? next;
      final api = await screen(t, FakeApi(userId: 'c'), pick: (_, _) async => next);
      await t.tap(key('add-place'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing, reason: 'no place chosen');
      next = fairmont;
      await t.tap(key('add-place'));
      await t.pumpAndSettle();
      await t.tap(find.text('Back'));
      await t.pumpAndSettle();
      await t.tap(key('add-place'));
      await t.pumpAndSettle();
      await name(t, '   ');
      expect(text(t, 'places-notice'), 'Give the place a name.');
      expect(api.calls.where((c) => c.startsWith('savePlace')), isEmpty);
      await t.tap(key('add-place'));
      await t.pumpAndSettle();
      await name(t, '  Hotel  ');
      expect(api.calls, contains('savePlace Hotel|Fairmont Royal York'));
    });

    testWidgets('saving under a name already used moves it; the same again changes nothing', (t) async {
      final api = await screen(t, FakeApi(userId: 'c')..savedPlaces = [const SavedPlace('s1', 'Home', elm)]);
      await t.tap(key('add-place'));
      await t.pumpAndSettle();
      await name(t, 'home');
      expect(text(t, 'places-notice'), 'Home now points to Fairmont Royal York.');
      expect(api.savedPlaces.single.place, fairmont);
      await t.tap(key('add-place'));
      await t.pumpAndSettle();
      await name(t, 'home');
      expect(text(t, 'places-notice'), 'home is already this place.');
    });

    testWidgets('recent places can be saved; removing one; a refusal is said', (t) async {
      final api = await screen(t, FakeApi(userId: 'c')
        ..savedPlaces = [const SavedPlace('s1', 'Home', elm)]
        ..recentPlaces = [casaLoma]);
      expect(find.descendant(of: key('recent-0'), matching: find.text('Casa Loma')), findsOneWidget);
      await t.tap(key('save-recent-0'));
      await t.pumpAndSettle();
      await name(t, 'Dinner');
      expect(api.calls, contains('savePlace Dinner|Casa Loma'));
      expect(key('recent-0'), findsNothing, reason: 'saved now');
      await t.tap(key('remove-place-s1'));
      await t.pumpAndSettle();
      expect(api.calls, contains('removePlace s1'));
      expect(text(t, 'places-notice'), 'Removed Home.');
      expect(key('saved-s1'), findsNothing);
      api.nextError = const ApiException('Could not remove the place. Try again.');
      await t.tap(key('remove-place-place-2'));
      await t.pumpAndSettle();
      expect(text(t, 'places-notice'), 'Could not remove the place. Try again.');
      expect(key('saved-place-2'), findsOneWidget);
      api.nextError = const ApiException('You can save up to 10 places. Remove one first.');
      await t.tap(key('add-place'));
      await t.pumpAndSettle();
      await name(t, 'Gym');
      expect(text(t, 'places-notice'), 'You can save up to 10 places. Remove one first.');
    });

    testWidgets('at ten: no more saving, and it says why', (t) async {
      await screen(t, FakeApi(userId: 'c')
        ..savedPlaces = [for (var i = 0; i < 10; i++) SavedPlace('s$i', 'Place $i', elm)]
        ..recentPlaces = [casaLoma]);
      expect(text(t, 'places-full'), 'You have saved 10 places. Remove one to add another.');
      expect(key('add-place'), findsNothing);
      expect(key('recent-0'), findsOneWidget);
      expect(key('save-recent-0'), findsNothing);
    });

    testWidgets('while saving or removing, the buttons wait', (t) async {
      final api = await screen(t, FakeApi(userId: 'c')
        ..savedPlaces = [const SavedPlace('s1', 'Home', elm)]
        ..recentPlaces = [casaLoma]);
      api.placeGate = Completer();
      await t.tap(key('remove-place-s1'));
      await t.pump();
      bool on(String k) => switch (t.widget(key(k))) {
            final IconButton b => b.onPressed != null,
            final ButtonStyleButton b => b.onPressed != null,
            _ => throw StateError(k),
          };
      expect([on('remove-place-s1'), on('add-place'), on('save-recent-0')], [false, false, false]);
      api.placeGate!.complete();
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('removePlace')), hasLength(1));
      expect(on('add-place'), isTrue);
    });

    testWidgets('a list that cannot load says so and tries again', (t) async {
      await screen(t, FakeApi(userId: 'c')..nextError = const ApiException('Could not load your places. Try again.'));
      expect(find.text('Could not load your places. Try again.'), findsOneWidget);
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(key('no-saved-places'), findsOneWidget);
    });
  });
}
