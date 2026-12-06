import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_chauffeur/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime.utc(2026, 12, 5, 20);

FakeApi partner({Set<PartnerKind> kinds = const {PartnerKind.services}, String role = 'provider'}) =>
    FakeApi(userId: 'p')..partner = PartnerStatus(role: role, approvedKinds: kinds);

Future<FakeApi> start(WidgetTester t, FakeApi api, {String tab = 'requests'}) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChauffeurApp(key: UniqueKey(), api: api, refreshEvery: null, now: () => now));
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

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

void main() {
  group('tabs and applying', () {
    test('a service partner gets Requests and Offers; a chauffeur who also offers services gets both sets', () {
      expect(tabsFor(const PartnerStatus(role: 'provider', approvedKinds: {PartnerKind.services})).map((t) => t.name),
          ['requests', 'documents', 'offers']);
      expect(
          tabsFor(const PartnerStatus(role: 'chauffeur', approvedKinds: {PartnerKind.chauffeur, PartnerKind.services}))
              .map((t) => t.name),
          ['drive', 'journeys', 'requests', 'documents', 'offers', 'hours']);
      expect(tabsFor(const PartnerStatus(role: 'customer', application: null)).map((t) => t.name), ['documents']);
    });

    testWidgets('services: the business name is optional, and sent when given', (t) async {
      t.view.physicalSize = const Size(1170, 2532);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final api = FakeApi(userId: 'u');
      await t.pumpWidget(ChauffeurApp(api: api, refreshEvery: null, now: () => now));
      await t.pumpAndSettle();
      expect(find.text('Services'), findsOneWidget);
      await tapOn(t, 'kind-services');
      expect(find.text('Business name (optional)'), findsOneWidget);
      await typeIn(t, 'display-name', 'Jordan Pike');
      await typeIn(t, 'phone', '416 555 0101');
      await tapOn(t, 'send-application');
      expect(api.calls, contains('apply services Jordan Pike 416 555 0101'));
    });

    testWidgets('services with a business name', (t) async {
      t.view.physicalSize = const Size(1170, 2532);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final api = FakeApi(userId: 'u');
      await t.pumpWidget(ChauffeurApp(api: api, refreshEvery: null, now: () => now));
      await t.pumpAndSettle();
      await tapOn(t, 'kind-services');
      await typeIn(t, 'display-name', 'Jordan Pike');
      await typeIn(t, 'phone', '416 555 0101');
      await typeIn(t, 'company', 'Pike Studio');
      await tapOn(t, 'send-application');
      expect(api.calls, contains('apply services Jordan Pike 416 555 0101 Pike Studio'));
    });
  });

  group('requests', () {
    testWidgets('new, booked and past, each with when, where, for whom and the note', (t) async {
      final api = partner()
        ..requestRows.addAll([
          fakeAddonRow(id: 'new', customer: 'Avery', note: 'Two of us.'),
          fakeAddonRow(id: 'booked', status: 'accepted', customer: 'Jamie'),
          fakeAddonRow(id: 'gone', status: 'cancelled', cancelledBy: 'customer', customer: 'Robin'),
        ]);
      await start(t, api);
      expect(api.calls, contains('myServiceDesk'));
      expect(find.text('Mon, Dec 7 · 7:40 PM to 8:40 PM ET'), findsNWidgets(3));
      expect(find.text('Pearson T3 · 6301 Silver Dart Dr'), findsNWidgets(3));
      expect(find.text('For Avery · CA\$300.00 + tax'), findsOneWidget);
      expect(find.text('“Two of us.”'), findsOneWidget);
      expect(text(t, 'request-status-new'), 'New request · answer by Sun, Dec 6 · 3:00 PM ET');
      expect(text(t, 'request-status-booked'), 'Accepted');
      expect(text(t, 'request-status-gone'), 'Cancelled by the customer');
      expect(find.byKey(const Key('accept-booked')), findsNothing);
      expect(find.byKey(const Key('withdraw-booked')), findsOneWidget, reason: 'not started: withdraw, not done');
      expect(find.byKey(const Key('done-booked')), findsNothing);
      expect(find.byKey(const Key('withdraw-gone')), findsNothing);
      expect(find.byKey(const Key('services-missing')), findsNothing);
    });

    testWidgets('accepting books it; it moves to Booked', (t) async {
      final api = partner()..requestRows.add(fakeAddonRow(id: 'new', customer: 'Avery'));
      await start(t, api);
      expect(find.text('Nothing booked.'), findsOneWidget);
      await tapOn(t, 'accept-new');
      expect(api.calls, contains('respondAddon new true'));
      expect(find.text('Accepted. It is booked.'), findsOneWidget);
      expect(text(t, 'request-status-new'), 'Accepted');
      expect(find.text('No new requests.'), findsOneWidget);
    });

    testWidgets('declining: going back sends nothing; the reason is optional', (t) async {
      final api = partner()
        ..requestRows.addAll([fakeAddonRow(id: 'a', customer: 'Avery'), fakeAddonRow(id: 'b', customer: 'Jamie')]);
      await start(t, api);
      await tapOn(t, 'decline-a');
      await t.tap(find.text('Back'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('respondAddon')), isEmpty);
      await tapOn(t, 'decline-a');
      await t.enterText(find.byKey(const Key('decline-reason')), ' Booked at a wedding. ');
      await t.tap(find.byKey(const Key('confirm-decline-reason')));
      await t.pumpAndSettle();
      expect(api.calls, contains('respondAddon a false Booked at a wedding.'));
      await tapOn(t, 'decline-b');
      await t.tap(find.byKey(const Key('confirm-decline-reason')));
      await t.pumpAndSettle();
      expect(api.calls, contains('respondAddon b false'));
      expect(text(t, 'request-status-b'), 'Declined');
    });

    testWidgets('withdrawing needs a reason, in the database\'s words', (t) async {
      final api = partner()..requestRows.add(fakeAddonRow(id: 'booked', status: 'accepted', customer: 'Jamie'));
      await start(t, api);
      await tapOn(t, 'withdraw-booked');
      await t.tap(find.text('Back'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('cancelAddon')), isEmpty, reason: 'going back sends nothing');
      await tapOn(t, 'withdraw-booked');
      await t.tap(find.byKey(const Key('confirm-withdraw-reason')));
      await t.pumpAndSettle();
      expect(find.text('Say why, so the customer knows.'), findsOneWidget);
      await tapOn(t, 'withdraw-booked');
      await t.enterText(find.byKey(const Key('withdraw-reason')), 'Camera broke.');
      await t.tap(find.byKey(const Key('confirm-withdraw-reason')));
      await t.pumpAndSettle();
      expect(api.calls, contains('cancelAddon booked Camera broke.'));
      expect(find.text('Withdrawn. The customer is told why.'), findsOneWidget);
      expect(text(t, 'request-status-booked'), 'Cancelled: Camera broke.');
    });

    testWidgets('once it has started: mark it done', (t) async {
      final api = partner()
        ..requestRows.add(fakeAddonRow(id: 'booked', status: 'accepted', customer: 'Jamie', canComplete: true));
      await start(t, api);
      expect(find.byKey(const Key('withdraw-booked')), findsNothing);
      await tapOn(t, 'done-booked');
      expect(api.calls, contains('completeAddon booked'));
      expect(find.text('Marked done.'), findsOneWidget);
      expect(text(t, 'request-status-booked'), 'Done');
    });

    testWidgets('a refusal is shown as the database says it, and the list is read again', (t) async {
      final api = partner()..requestRows.add(fakeAddonRow(id: 'new', customer: 'Avery'));
      await start(t, api);
      api.nextError = const ApiException('You already have an add-on booked at that time.');
      await tapOn(t, 'accept-new');
      expect(api.calls.last, 'myServiceDesk');
      expect(text(t, 'request-status-new'), startsWith('New request'));
      expect(find.text('You already have an add-on booked at that time.'), findsOneWidget);
    });

    testWidgets('documents missing: said, with where to fix it', (t) async {
      final api = partner()..serviceMissing = ['Police background check'];
      await start(t, api);
      expect(text(t, 'services-missing'),
          'Customers do not see your offers until these are approved: Police background check. Upload them in Documents.');
    });

    testWidgets('could not load: try again', (t) async {
      final api = partner();
      t.view.physicalSize = const Size(1170, 2532);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(ChauffeurApp(api: api, refreshEvery: null, now: () => now));
      expect(api.calls, ['partnerStatus']);
      api.nextError = const ApiException('Could not load your offers. Try again.');
      await t.pumpAndSettle();
      expect(find.text('Could not load your offers. Try again.'), findsWidgets);
      await t.tap(find.text('Try again').first);
      await t.pumpAndSettle();
      expect(find.text('No new requests.'), findsOneWidget);
    });
  });

  group('offers', () {
    testWidgets('listed with what each costs and whether customers see it', (t) async {
      final api = partner()
        ..offerRows.addAll([
          fakeOfferRow(),
          fakeOfferRow(id: 'chef', category: 'chef', title: 'Dinner for two', missing: ['Food handler certificate']),
          fakeOfferRow(id: 'hidden', title: 'Old shoot', hidden: true, hiddenNote: 'Add photos of your work first.'),
          fakeOfferRow(id: 'off', title: 'Winter shoot', active: false),
        ]);
      await start(t, api, tab: 'offers');
      expect(find.text('Photo and video · CA\$300.00 + tax · 1 h · At the drop-off · 1 day\'s notice'), findsWidgets);
      expect(text(t, 'offer-standing-offer-1'), 'Shown to customers.');
      expect(text(t, 'offer-standing-chef'), 'Not shown yet: Food handler certificate needed.');
      expect(text(t, 'offer-standing-hidden'), 'Hidden by the desk: Add photos of your work first.');
      expect(text(t, 'offer-standing-off'), 'Switched off: customers do not see it.');
    });

    testWidgets('a new offer: checked in the database\'s words, then sent with exactly its fields', (t) async {
      final api = partner();
      await start(t, api, tab: 'offers');
      expect(find.textContaining('No offers yet.'), findsOneWidget);
      await tapOn(t, 'add-offer');
      await tapOn(t, 'save-offer');
      expect(find.text('Choose what kind of service this is.'), findsOneWidget);
      await tapOn(t, 'offer-category');
      await t.tap(find.text('Private chef').last);
      await t.pumpAndSettle();
      expect(find.textContaining('food handler certificate'), findsOneWidget);
      await tapOn(t, 'offer-category');
      await t.tap(find.text('Makeup and hair').last);
      await t.pumpAndSettle();
      await typeIn(t, 'offer-title', 'Makeup before you leave');
      await typeIn(t, 'offer-price', '9');
      await tapOn(t, 'save-offer');
      expect(find.text('Set a price between \$10 and \$10,000.'), findsOneWidget);
      await typeIn(t, 'offer-price', '150');
      await tapOn(t, 'save-offer');
      expect(find.text('Choose where it happens: at the pickup or at the drop-off.'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('saveOffer')), isEmpty, reason: 'nothing sent until it is right');
      await tapOn(t, 'place-pickup');
      await reveal(t, find.byKey(const Key('offer-duration')));
      await t.tap(find.byKey(const Key('offer-duration')));
      await t.pumpAndSettle();
      await t.tap(find.text('1 h 30 min').last);
      await t.pumpAndSettle();
      await tapOn(t, 'save-offer');
      expect(api.calls.where((c) => c.startsWith('saveOffer')), [
        'saveOffer category=beauty title=Makeup before you leave description= price_minor=15000 duration_minutes=90 '
            'min_notice_hours=24 place=pickup active=true',
      ]);
      expect(find.byKey(const Key('save-offer')), findsNothing, reason: 'back to the list');
      expect(find.text('Makeup before you leave'), findsOneWidget);
    });

    testWidgets('a change keeps the id; switching off is sent; a refusal stays on the form', (t) async {
      final api = partner()..offerRows.add(fakeOfferRow(hidden: true, hiddenNote: 'Add photos of your work first.'));
      await start(t, api, tab: 'offers');
      await t.tap(find.byKey(const Key('offer-offer-1')));
      await t.pumpAndSettle();
      expect(find.text('Hidden by the desk: Add photos of your work first.'), findsOneWidget);
      expect((t.widget(find.byKey(const Key('offer-price'))) as TextField).controller!.text, '300.00');
      await tapOn(t, 'offer-active');
      api.nextError = const ApiException('This needs your Food handler certificate (Ontario; for chef offers) approved first. '
          'Upload it in Documents.');
      await tapOn(t, 'save-offer');
      expect(find.textContaining('approved first'), findsOneWidget);
      await tapOn(t, 'save-offer');
      expect(api.calls.lastWhere((c) => c.startsWith('saveOffer')),
          'saveOffer id=offer-1 category=photo_video title=Arrival portraits description=Twenty edited photos. '
          'price_minor=30000 duration_minutes=60 min_notice_hours=24 place=dropoff active=false');
      expect(find.byKey(const Key('save-offer')), findsNothing);
    });
  });
}
