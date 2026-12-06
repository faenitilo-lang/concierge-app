import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_chauffeur/app.dart';
import 'package:concierge_chauffeur/pickers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime.utc(2026, 12, 5, 20);

FakeApi host({Set<PartnerKind> kinds = const {PartnerKind.host}}) =>
    FakeApi(userId: 'h')..partner = PartnerStatus(role: 'provider', approvedKinds: kinds);

Future<FakeApi> start(WidgetTester t, FakeApi api, {String tab = 'stays', DateTimeRange? days}) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChauffeurApp(key: UniqueKey(), api: api, refreshEvery: null, now: () => now,
      pickers: Pickers(days: (_, _) async => days)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key('tab-$tab')));
  await t.pumpAndSettle();
  return api;
}

/// Brings a widget on screen without pulling the list down (which would read it again).
Future<void> reveal(WidgetTester t, Finder f) async {
  final list = find.byType(Scrollable).first;
  for (final step in [-200.0, 200.0]) {
    for (var i = 0; i < 30 && f.evaluate().isEmpty; i++) {
      final p = t.state<ScrollableState>(list).position;
      if ((step < 0 && p.pixels <= p.minScrollExtent) || (step > 0 && p.pixels >= p.maxScrollExtent)) break;
      p.jumpTo((p.pixels + step).clamp(p.minScrollExtent, p.maxScrollExtent));
      await t.pump();
    }
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
}

Future<void> tapOn(WidgetTester t, String key) async {
  await reveal(t, find.byKey(Key(key)));
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

Future<void> typeIn(WidgetTester t, String key, String text) async {
  await reveal(t, find.byKey(Key(key)));
  await t.enterText(find.byKey(Key(key)), text);
  await t.pumpAndSettle();
}

Future<void> choose(WidgetTester t, String key, String item) async {
  await tapOn(t, key);
  await t.tap(find.text(item).last);
  await t.pumpAndSettle();
}

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

void main() {
  group('tabs and applying', () {
    test('a host gets Stays and Places; with services too, both sets', () {
      expect(tabsFor(const PartnerStatus(role: 'provider', approvedKinds: {PartnerKind.host})).map((t) => t.name),
          ['stays', 'documents', 'places']);
      expect(
          tabsFor(const PartnerStatus(role: 'provider', approvedKinds: {PartnerKind.services, PartnerKind.host}))
              .map((t) => t.name),
          ['requests', 'stays', 'documents', 'offers', 'places']);
      expect(tabsFor(const PartnerStatus(role: 'provider', approvedKinds: {PartnerKind.services})).map((t) => t.name),
          isNot(contains('places')));
    });

    testWidgets('applying as a host asks for an optional business name', (t) async {
      final api = FakeApi(userId: 'n');
      t.view.physicalSize = const Size(1170, 2532);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(ChauffeurApp(api: api, refreshEvery: null, now: () => now));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('company')), findsNothing);
      await tapOn(t, 'kind-host');
      expect(find.text('Business name (optional)'), findsOneWidget);
      await typeIn(t, 'display-name', 'Morgan Vale');
      await typeIn(t, 'phone', '416 555 0199');
      await typeIn(t, 'company', 'Vale Villas');
      await tapOn(t, 'send-application');
      expect(api.calls, contains('apply host Morgan Vale 416 555 0199 Vale Villas'));
    });
  });

  group('stays', () {
    testWidgets('a new request: who, when, the total and the deadline; accepting is said', (t) async {
      final api = host()..hostBookingRows.add(fakeStayRow(guest: 'Avery', note: 'Two of us, arriving late.'));
      await start(t, api);
      expect(find.text('Lakeside villa'), findsOneWidget);
      expect(find.text('Fri, Dec 18 to Mon, Dec 21 · 3 nights'), findsOneWidget);
      expect(text(t, 'stay-who-stay-1'), 'Avery · 2 guests · CA\$2,994.50');
      expect(find.text('“Two of us, arriving late.”'), findsOneWidget);
      expect(text(t, 'stay-status-stay-1'), 'New request · answer by Sun, Dec 6 · 3:00 PM ET');
      expect(find.byKey(const Key('cancel-stay-stay-1')), findsNothing);
      expect(find.text('LAST 30 DAYS'), findsNothing);
      await tapOn(t, 'accept-stay-stay-1');
      expect(api.calls, contains('respondStay stay-1 true'));
      expect(text(t, 'stays-notice'), 'Accepted. The guest is given the address.');
      expect(text(t, 'stay-status-stay-1'), 'Accepted');
      expect(find.byKey(const Key('accept-stay-stay-1')), findsNothing);
      expect(find.byKey(const Key('cancel-stay-stay-1')), findsOneWidget);
    });

    testWidgets('declining asks first; going back sends nothing; the reason is optional and sent trimmed', (t) async {
      final api = host()
        ..hostBookingRows.addAll([fakeStayRow(guest: 'Avery'), fakeStayRow(id: 'stay-2', guest: 'Sam', yacht: true)]);
      await start(t, api);
      expect(find.text('Sat, Dec 12 · 2:00 PM to 6:00 PM ET · 4 hours'), findsOneWidget);
      await tapOn(t, 'decline-stay-stay-1');
      await t.tap(find.text('Back'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('respondStay')), isEmpty);
      await tapOn(t, 'decline-stay-stay-1');
      await t.enterText(find.byKey(const Key('decline-reason')), '  Closed that week. ');
      await t.tap(find.byKey(const Key('confirm-decline-reason')));
      await t.pumpAndSettle();
      expect(api.calls, contains('respondStay stay-1 false Closed that week.'));
      await tapOn(t, 'decline-stay-stay-2');
      await t.tap(find.byKey(const Key('confirm-decline-reason')));
      await t.pumpAndSettle();
      expect(api.calls, contains('respondStay stay-2 false'));
      expect(text(t, 'stays-notice'), 'Declined.');
      await reveal(t, find.byKey(const Key('stay-status-stay-2')));
      expect(text(t, 'stay-status-stay-1'), 'Declined');
      expect(find.text('LAST 30 DAYS'), findsOneWidget);
      expect(find.text('No new requests.'), findsOneWidget);
    });

    testWidgets('cancelling a booking needs a reason the guest reads; the database\'s refusal is shown', (t) async {
      final api = host()..hostBookingRows.add(fakeStayRow(status: 'accepted', guest: 'Avery'));
      await start(t, api);
      expect(find.text('No new requests.'), findsOneWidget);
      await tapOn(t, 'cancel-stay-stay-1');
      await t.tap(find.text('Back'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('cancelStay')), isEmpty);
      await tapOn(t, 'cancel-stay-stay-1');
      await t.tap(find.byKey(const Key('confirm-cancel-reason')));
      await t.pumpAndSettle();
      expect(api.calls, contains('cancelStay stay-1 0 '));
      expect(text(t, 'stays-notice'), 'Say why, so the guest knows.');
      expect(text(t, 'stay-status-stay-1'), 'Accepted');
      await tapOn(t, 'cancel-stay-stay-1');
      await t.enterText(find.byKey(const Key('cancel-reason')), 'A burst pipe.');
      await t.tap(find.byKey(const Key('confirm-cancel-reason')));
      await t.pumpAndSettle();
      expect(api.calls, contains('cancelStay stay-1 0 A burst pipe.'));
      expect(text(t, 'stays-notice'), 'Cancelled. The guest is told why.');
      expect(text(t, 'stay-status-stay-1'), 'Cancelled: A burst pipe.');
      expect(find.byKey(const Key('cancel-stay-stay-1')), findsNothing);
    });

    testWidgets('what happened to each, and documents still missing', (t) async {
      final api = host()
        ..hostMissing = ['Liability insurance for the place or the boat']
        ..hostBookingRows.addAll([
          fakeStayRow(id: 'a', status: 'cancelled', cancelledBy: 'customer', guest: 'Avery'),
          fakeStayRow(id: 'b', status: 'expired', guest: 'Sam'),
          fakeStayRow(id: 'c', status: 'completed', guest: 'Lee'),
        ]);
      await start(t, api);
      expect(text(t, 'host-missing'),
          'Guests do not see your places until these are approved: Liability insurance for the place or the boat. '
          'Upload them in Documents.');
      await reveal(t, find.byKey(const Key('stay-c')));
      expect(text(t, 'stay-status-a'), 'Cancelled by the guest');
      expect(text(t, 'stay-status-b'), 'Expired');
      expect(text(t, 'stay-status-c'), 'Completed');
      expect(find.text('Nothing is charged yet: the guest\'s total is recorded and paid out later.'), findsOneWidget);
    });

    testWidgets('could not load: said, and tried again', (t) async {
      final api = host();
      t.view.physicalSize = const Size(1170, 2532);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(ChauffeurApp(api: api, refreshEvery: null, now: () => now));
      api.nextError = const ApiException('Could not load your stays. Try again.');
      await t.pumpAndSettle();
      expect(find.text('Could not load your stays. Try again.'), findsOneWidget);
      api.hostBookingRows.add(fakeStayRow(guest: 'Avery'));
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('stay-stay-1')), findsOneWidget);
    });
  });

  group('places', () {
    testWidgets('add a place: checked in the database\'s words, then saved with exactly its fields', (t) async {
      final api = host();
      await start(t, api, tab: 'places');
      expect(find.text('No places yet. Add a villa, a private residence or a yacht guests can ask to book.'),
          findsOneWidget);
      await tapOn(t, 'add-listing');
      await tapOn(t, 'save-listing');
      expect(text(t, 'listing-error'), 'Choose what kind of place this is.');
      expect(api.calls.where((c) => c.startsWith('saveListing')), isEmpty);
      await choose(t, 'listing-kind', 'Villa');
      await typeIn(t, 'listing-title', 'Cedar House');
      await typeIn(t, 'listing-area', 'Prince Edward County');
      await typeIn(t, 'listing-address', '4 Orchard Lane, Picton');
      await tapOn(t, 'save-listing');
      expect(text(t, 'listing-error'), 'Set a price per night between \$50 and \$100,000.');
      await typeIn(t, 'listing-price', '650');
      expect(text(t, 'listing-terms'),
          'Guests read: Free to cancel until 14 days before it starts; after that 50% of the total is kept.');
      await choose(t, 'listing-late', '0%');
      expect(text(t, 'listing-terms'), 'Guests read: Free to cancel until it starts.');
      await choose(t, 'listing-late', '100%');
      await choose(t, 'listing-free-days', '30 days before');
      expect(text(t, 'listing-terms'),
          'Guests read: Free to cancel until 30 days before it starts; after that 100% of the total is kept.');
      await tapOn(t, 'save-listing');
      expect(api.calls.where((c) => c.startsWith('saveListing')).single,
          'saveListing kind=villa title=Cedar House description= area=Prince Edward County '
          'address=4 Orchard Lane, Picton max_guests=4 bedrooms=2 price_minor=65000 fee_minor=0 min_units=1 '
          'notice_hours=48 free_cancel_days=30 late_cancel_percent=100 active=true');
      expect(text(t, 'places-notice'), 'Added.');
      expect(find.text('Villa · Prince Edward County · CA\$650.00 a night'), findsOneWidget);
      expect(find.text('Up to 4 guests · 2 bedrooms · 1 night or more'), findsOneWidget);
      expect(text(t, 'listing-standing-listing-1'), 'Shown to guests.');
    });

    testWidgets('a yacht is by the hour: its labels, its shortest charter, and its documents', (t) async {
      final api = host();
      await start(t, api, tab: 'places');
      await tapOn(t, 'add-listing');
      await choose(t, 'listing-kind', 'Yacht');
      expect(find.textContaining('Yachts need your vessel licence'), findsOneWidget);
      expect(find.text('Marina and berth'), findsOneWidget);
      expect(find.text('Cabins'), findsOneWidget);
      expect(find.text('Price an hour before tax (CA\$)'), findsOneWidget);
      expect(find.text('Crew and fuel fee, once per booking (CA\$)'), findsOneWidget);
      expect(find.text('Shortest charter'), findsOneWidget);
      await tapOn(t, 'listing-min');
      expect(find.text('12 hours'), findsWidgets);
      expect(find.text('13 hours'), findsNothing);
    });

    testWidgets('change a place: the form starts from it, a refusal is shown, the change is sent with its id',
        (t) async {
      final api = host()..listingRows.add(fakeListingRow(hidden: true, hiddenNote: 'Photos needed.'));
      await start(t, api, tab: 'places');
      expect(text(t, 'listing-standing-listing-1'), 'Hidden by the desk: Photos needed.');
      await tapOn(t, 'edit-listing-listing-1');
      expect(find.text('Change the place'), findsOneWidget);
      await reveal(t, find.text('Hidden by the desk: Photos needed.'));
      expect(find.text('Hidden by the desk: Photos needed.'), findsOneWidget);
      expect((t.widget(find.byKey(const Key('listing-price'))) as TextField).controller!.text, '800.00');
      expect((t.widget(find.byKey(const Key('listing-fee'))) as TextField).controller!.text, '250.00');
      await typeIn(t, 'listing-title', 'Lakeside villa with dock');
      api.nextError = const ApiException('A place that has been booked keeps its kind. List a new one instead.');
      await tapOn(t, 'save-listing');
      expect(text(t, 'listing-error'), 'A place that has been booked keeps its kind. List a new one instead.');
      await tapOn(t, 'save-listing');
      final sent = api.calls.lastWhere((c) => c.startsWith('saveListing'));
      expect(sent, startsWith('saveListing id=listing-1 kind=villa title=Lakeside villa with dock '));
      expect(sent, contains('price_minor=80000 fee_minor=25000 min_units=2'));
      expect(text(t, 'places-notice'), 'Saved.');
      expect(find.text('Lakeside villa with dock'), findsOneWidget);
    });

    testWidgets('a place switched off, or waiting for documents, says so', (t) async {
      final api = host()
        ..listingRows.addAll([
          fakeListingRow(active: false),
          fakeListingRow(id: 'listing-2', kind: 'yacht', title: 'Harbour cruiser', missing: ['Vessel licence']),
        ]);
      await start(t, api, tab: 'places');
      expect(text(t, 'listing-standing-listing-1'), 'Switched off: guests do not see it.');
      await reveal(t, find.byKey(const Key('listing-standing-listing-2')));
      expect(text(t, 'listing-standing-listing-2'), 'Not shown yet: Vessel licence needed.');
      expect(find.text('Up to 8 guests · 2 cabins · 2 hours or more'), findsOneWidget);
    });

    testWidgets('block days: chosen, confirmed with an optional note, listed, and opened again', (t) async {
      final api = host()..listingRows.add(fakeListingRow());
      await start(t, api, tab: 'places',
          days: DateTimeRange(start: DateTime(2026, 12, 24), end: DateTime(2026, 12, 26)));
      await tapOn(t, 'block-days-listing-1');
      expect(find.text('Block Thu, Dec 24 to Sat, Dec 26?'), findsOneWidget);
      await t.tap(find.text('Back'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('blockDates')), isEmpty);
      await tapOn(t, 'block-days-listing-1');
      await t.enterText(find.byKey(const Key('block-note')), ' Family week ');
      await t.tap(find.byKey(const Key('confirm-block')));
      await t.pumpAndSettle();
      expect(api.calls, contains('blockDates listing-1 2026-12-24 2026-12-26 Family week'));
      expect(text(t, 'places-notice'), 'Blocked.');
      expect(find.text('Thu, Dec 24 to Sat, Dec 26 · Family week'), findsOneWidget);
      await tapOn(t, 'unblock-block-1');
      expect(api.calls, contains('unblockDates block-1'));
      expect(text(t, 'places-notice'), 'Those days are open again.');
      expect(find.byKey(const Key('block-block-1')), findsNothing);
    });

    testWidgets('a block without a note sends none; a refusal is shown; nothing chosen sends nothing', (t) async {
      final api = host()..listingRows.add(fakeListingRow());
      await start(t, api, tab: 'places', days: DateTimeRange(start: DateTime(2026, 12, 24), end: DateTime(2026, 12, 24)));
      await tapOn(t, 'block-days-listing-1');
      expect(find.text('Block Thu, Dec 24?'), findsOneWidget);
      api.nextError = const ApiException('You have a booking on those days. Cancel it first if you must.');
      await t.tap(find.byKey(const Key('confirm-block')));
      await t.pumpAndSettle();
      expect(api.calls, contains('blockDates listing-1 2026-12-24 2026-12-24'));
      expect(text(t, 'places-notice'), 'You have a booking on those days. Cancel it first if you must.');

      final api2 = host()..listingRows.add(fakeListingRow());
      await start(t, api2, tab: 'places');
      await tapOn(t, 'block-days-listing-1');
      expect(find.byKey(const Key('confirm-block')), findsNothing);
      expect(api2.calls.where((c) => c.startsWith('blockDates')), isEmpty);
    });
  });
}
