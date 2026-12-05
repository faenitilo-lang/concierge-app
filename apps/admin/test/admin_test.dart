import 'package:concierge_admin/app.dart';
import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final opened = <Uri>[];

Future<FakeApi> start(WidgetTester t, FakeApi api) async {
  t.view.physicalSize = const Size(1400, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  opened.clear();
  await t.pumpWidget(AdminApp(api: api, openUrl: (u) async => opened.add(u)));
  await t.pumpAndSettle();
  return api;
}

Rate rate(Category c) => Rate.fromRow({
      'category': c.db, 'active': true, 'base_minor': 2500, 'per_km_minor': 285, 'per_min_minor': 75,
      'min_fare_minor': 9500, 'hourly_minor': 13500, 'min_hours': 2, 'cancel_fee_minor': 2500,
      'free_cancel_minutes': 60, 'included_km_per_hour': 25, 'free_wait_minutes': 10, 'wait_per_min_minor': 150,
      'extra_stop_minor': 1500, 'over_km_minor': 300, 'seats': 6, 'bags': 6,
    })!;

void main() {
  testWidgets('someone who is not an admin is turned away', (t) async {
    await start(t, FakeApi(userId: 'c'));
    expect(find.byKey(const Key('not-admin')), findsOneWidget);
  });

  testWidgets('the desk has no sign-up', (t) async {
    await start(t, FakeApi());
    expect(find.text('New here? Create an account'), findsNothing);
  });

  testWidgets('rides: the ones needing a chauffeur can be sent out again', (t) async {
    final api = FakeApi(userId: 'a', role: 'admin')
      ..rides.addAll([fakeRide(id: 'x', status: RideStatus.noDriver), fakeRide(id: 'y', status: RideStatus.completed)]);
    await start(t, api);
    expect(find.byKey(const Key('ride-x')), findsNothing, reason: 'no_driver is final, not open');
    await t.tap(find.text('Need a chauffeur'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('ride-y')), findsNothing);
    await t.tap(find.byKey(const Key('dispatch-x')));
    await t.pumpAndSettle();
    expect(api.calls, contains('dispatch x'));
  });

  testWidgets('a rate edit sends only what changed, in cents', (t) async {
    final api = FakeApi(userId: 'a', role: 'admin')..rateList.add(rate(Category.blackSuv));
    await start(t, api);
    await t.tap(find.text('Rates'));
    await t.pumpAndSettle();
    expect(find.text('Base fare: CA\$25.00'), findsOneWidget);
    await t.tap(find.byKey(const Key('edit-black_suv')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('rate-base_minor')), '27.50');
    await t.enterText(find.byKey(const Key('rate-min_hours')), '3');
    await t.tap(find.byKey(const Key('save-rate')));
    await t.pumpAndSettle();
    expect(api.calls, contains('setRate black_suv base_minor=2750,min_hours=3'));
  });

  testWidgets('a rate that is not an amount is not sent', (t) async {
    final api = FakeApi(userId: 'a', role: 'admin')..rateList.add(rate(Category.blackSuv));
    await start(t, api);
    await t.tap(find.text('Rates'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('edit-black_suv')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('rate-per_km_minor')), '2.855');
    await t.tap(find.byKey(const Key('save-rate')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('rate-problem')), findsOneWidget);
    expect(api.calls.where((c) => c.startsWith('setRate')), isEmpty);
  });

  testWidgets('adding a chauffeur finds them by email; someone not signed up is said', (t) async {
    final api = FakeApi(userId: 'a', role: 'admin');
    await start(t, api);
    await t.tap(find.text('Chauffeurs'));
    await t.pumpAndSettle();
    Future<void> add() async {
      await t.tap(find.byKey(const Key('add-chauffeur')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('chauffeur-email')), 'sam@example.test');
      await t.enterText(find.byKey(const Key('chauffeur-name')), 'Sam');
      await t.tap(find.byKey(const Key('confirm-add')));
      await t.pumpAndSettle();
    }

    await add();
    expect(find.text('Nobody has signed up with that email yet.'), findsOneWidget);
    expect(api.calls.where((c) => c.startsWith('makeChauffeur')), isEmpty);
    api.person = const Person('u-sam', 'Sam Ortiz', 'customer');
    await t.pump(const Duration(seconds: 5));
    await add();
    expect(api.calls, contains('makeChauffeur u-sam Sam'));
  });

  testWidgets('approving a chauffeur and their car', (t) async {
    final api = FakeApi(userId: 'a', role: 'admin')
      ..chauffeurList.add(const ChauffeurAdmin(id: 'd1', name: 'Sam', approved: false, online: false,
          vehicleId: 'v1', vehicleLine: 'Black Cadillac Escalade · A1', vehicleCategory: Category.blackSuv));
    await start(t, api);
    await t.tap(find.text('Chauffeurs'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('approve-d1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('approve-car-v1')));
    await t.pumpAndSettle();
    expect(api.calls, containsAll(['approveChauffeur d1 true', 'approveVehicle v1 true']));
  });

  group('partners', () {
    ReviewDocument doc(String id, {String status = 'pending', String? owner, String? vehicle}) => ReviewDocument(
        id: id, docType: 'drivers_licence', label: 'Driver\'s licence (Ontario G)', filePath: 'u1/$id.pdf',
        expiresOn: DateTime.utc(2027, 6, 30), status: status, ownerName: owner, vehicle: vehicle);

    ReviewApplication app(String id, {List<String> missing = const [], List<ReviewDocument> docs = const []}) =>
        ReviewApplication(id: id, kind: PartnerKind.ownerDriver, status: ApplicationStatus.submitted,
            displayName: 'Sam Ortiz', phone: '416 555 0100', email: 'sam@example.test', missing: missing, documents: docs);

    Future<FakeApi> openPartners(WidgetTester t, FakeApi api) async {
      await start(t, api);
      await t.tap(find.text('Partners'));
      await t.pumpAndSettle();
      return api;
    }

    testWidgets('an application shows what is still needed; Approve waits for it', (t) async {
      await openPartners(t, FakeApi(userId: 'a', role: 'admin')
        ..applicationList.add(app('a1', missing: ['Police background check'], docs: [doc('d1')])));
      expect(find.text('Sam Ortiz · Owner-driver'), findsOneWidget);
      expect(find.text('Still needed: Police background check'), findsOneWidget);
      expect(t.widget<FilledButton>(find.byKey(const Key('approve-a1'))).onPressed, isNull);
    });

    testWidgets('approving a complete application sends it and reads the list again', (t) async {
      final api = await openPartners(t, FakeApi(userId: 'a', role: 'admin')..applicationList.add(app('a1')));
      await t.tap(find.byKey(const Key('approve-a1')));
      await t.pumpAndSettle();
      expect(api.calls, contains('reviewApplication a1 approve'));
      expect(api.calls.where((c) => c.startsWith('applications')).length, 2);
      expect(find.byKey(const Key('application-a1')), findsNothing);
    });

    testWidgets('asking for changes needs a note; cancelling sends nothing', (t) async {
      final api = await openPartners(t, FakeApi(userId: 'a', role: 'admin')..applicationList.add(app('a1')));
      await t.tap(find.byKey(const Key('changes-a1')));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('reviewApplication')), isEmpty);
      await t.tap(find.byKey(const Key('changes-a1')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('review-note')), 'Use your legal first name.');
      await t.tap(find.byKey(const Key('confirm-note')));
      await t.pumpAndSettle();
      expect(api.calls, contains('reviewApplication a1 changes Use your legal first name.'));
    });

    testWidgets('a document opens through a short-lived link', (t) async {
      final api = await openPartners(t, FakeApi(userId: 'a', role: 'admin')..applicationList.add(app('a1', docs: [doc('d1')])));
      await t.tap(find.byKey(const Key('view-d1')));
      await t.pumpAndSettle();
      expect(api.calls, contains('documentUrl u1/d1.pdf'));
      expect(opened.single.toString(), 'https://files.example.test/u1/d1.pdf?token=short');
    });

    testWidgets('a rejected document needs a reason; the database\'s sentence is shown', (t) async {
      final api = await openPartners(t, FakeApi(userId: 'a', role: 'admin')..applicationList.add(app('a1', docs: [doc('d1')])));
      await t.tap(find.byKey(const Key('reject-doc-d1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('confirm-note')));
      await t.pumpAndSettle();
      expect(find.text('Say what is wrong, so they can fix it.'), findsOneWidget);
      await t.tap(find.byKey(const Key('reject-doc-d1')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('review-note')), 'The photo is blurred.');
      await t.tap(find.byKey(const Key('confirm-note')));
      await t.pumpAndSettle();
      expect(api.calls, contains('reviewDocument d1 false The photo is blurred.'));
    });

    testWidgets('documents already decided offer only View', (t) async {
      await openPartners(t, FakeApi(userId: 'a', role: 'admin')
        ..applicationList.add(app('a1', docs: [doc('d1', status: 'approved')])));
      expect(find.byKey(const Key('view-d1')), findsOneWidget);
      expect(find.byKey(const Key('approve-doc-d1')), findsNothing);
    });

    testWidgets('documents to review: renewals and cars, with who sent them', (t) async {
      final api = FakeApi(userId: 'a', role: 'admin')
        ..documentList.add(doc('d9', owner: 'Lakeshore Cars', vehicle: 'Black GMC Yukon Denali · CNCG1'));
      await openPartners(t, api);
      await t.tap(find.byKey(const Key('tab-documents')));
      await t.pumpAndSettle();
      expect(find.text('Lakeshore Cars · Black GMC Yukon Denali · CNCG1'), findsOneWidget);
      await t.tap(find.byKey(const Key('approve-doc-d9')));
      await t.pumpAndSettle();
      expect(api.calls, contains('reviewDocument d9 true'));
      expect(find.text('No documents waiting.'), findsOneWidget);
    });
  });
}
