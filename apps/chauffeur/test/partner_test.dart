import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_chauffeur/app.dart';
import 'package:concierge_chauffeur/documents_tab.dart';
import 'package:concierge_chauffeur/pickers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime.utc(2026, 12, 5, 20);
final today = DateTime(2026, 12, 5);

/// Files and dates handed to the screens instead of the phone's pickers.
PickedFile? nextFile = const PickedFile('licence.jpg', [1, 2, 3]);
DateTime? nextDate = DateTime(2027, 6, 30);
final pickers = Pickers(file: () async => nextFile, date: (_, _) async => nextDate);

Future<FakeApi> start(WidgetTester t, FakeApi api) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChauffeurApp(key: UniqueKey(), api: api, refreshEvery: null, now: () => now, pickers: pickers));
  await t.pumpAndSettle();
  return api;
}

Future<void> reveal(WidgetTester t, Finder f) async {
  final list = find.byType(Scrollable).first;
  await t.drag(list, const Offset(0, 3000));
  await t.pumpAndSettle();
  await t.scrollUntilVisible(f, 200, scrollable: list);
  await t.pumpAndSettle();
}

Future<void> typeIn(WidgetTester t, String key, String text) async {
  await reveal(t, find.byKey(Key(key)));
  await t.enterText(find.byKey(Key(key)), text);
  await t.pumpAndSettle();
}

Future<void> tapOn(WidgetTester t, String key) async {
  await reveal(t, find.byKey(Key(key)));
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

DocumentStatus doc(String type, String label, DocState s,
        {DateTime? expires, bool renewal = false, String? note, String? car}) =>
    DocumentStatus(docType: type, label: label, state: s, expiresOn: expires, renewalPending: renewal, note: note,
        vehicleId: car);

PartnerApplication application(ApplicationStatus s, {PartnerKind kind = PartnerKind.chauffeur, String? note}) =>
    PartnerApplication(id: 'app-1', kind: kind, status: s, displayName: 'Sam Ortiz', phone: '416 555 0100', reviewNote: note);

PartnerVehicle car(String id, {bool approved = false, String? driver, bool mine = false, String? invited}) =>
    PartnerVehicle(id: id, category: Category.blackSuv, make: 'GMC', model: 'Yukon Denali', colour: 'Black',
        plate: 'CNCG$id', year: 2025, approved: approved, driverName: driver, driverIsMe: mine, invitedName: invited);

void main() {
  setUp(() {
    nextFile = const PickedFile('licence.jpg', [1, 2, 3]);
    nextDate = DateTime(2027, 6, 30);
  });

  group('applying', () {
    testWidgets('the form\'s own check speaks first and nothing is sent', (t) async {
      final api = await start(t, FakeApi(userId: 'u'));
      await t.tap(find.byKey(const Key('kind-chauffeur')));
      await typeIn(t, 'display-name', 'Sam Ortiz');
      await tapOn(t, 'send-application');
      expect(find.text('Enter a phone number the desk can reach you on.'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('apply')), isEmpty);
    });

    testWidgets('a fleet is asked its company\'s name', (t) async {
      final api = await start(t, FakeApi(userId: 'u'));
      expect(find.byKey(const Key('company')), findsNothing);
      await t.tap(find.byKey(const Key('kind-fleet')));
      await t.pumpAndSettle();
      await typeIn(t, 'display-name', 'Lakeshore Cars');
      await typeIn(t, 'phone', '416 555 0100');
      await tapOn(t, 'send-application');
      expect(find.text('Enter your company\'s name.'), findsOneWidget);
      await typeIn(t, 'company', 'Lakeshore Cars Ltd.');
      await tapOn(t, 'send-application');
      expect(api.calls, contains('apply fleet Lakeshore Cars 416 555 0100 Lakeshore Cars Ltd.'));
    });

    testWidgets('once sent: the banner, and the documents to upload', (t) async {
      final api = FakeApi(userId: 'u');
      await start(t, api);
      await t.tap(find.byKey(const Key('kind-chauffeur')));
      await typeIn(t, 'display-name', 'Sam Ortiz');
      await typeIn(t, 'phone', '416 555 0100');
      api.partner = PartnerStatus(role: 'customer', application: application(ApplicationStatus.submitted),
          documents: [doc('drivers_licence', 'Driver\'s licence (Ontario G)', DocState.missing)]);
      await tapOn(t, 'send-application');
      expect(api.calls.where((c) => c.startsWith('apply')).length, 1);
      expect(find.byKey(const Key('application-banner')), findsOneWidget);
      expect(find.textContaining('is with the desk'), findsOneWidget);
      expect(find.text('Driver\'s licence (Ontario G)'), findsOneWidget);
      expect(find.byKey(const Key('tab-drive')), findsNothing);
    });

    testWidgets('changes asked for: the note, and the form comes back filled in', (t) async {
      final api = FakeApi(userId: 'u')
        ..partner = PartnerStatus(role: 'customer',
            application: application(ApplicationStatus.changesRequested, note: 'Use your legal first name.'));
      await start(t, api);
      expect(find.text('The desk asked for changes: Use your legal first name.'), findsOneWidget);
      await t.tap(find.byKey(const Key('edit-application')));
      await t.pumpAndSettle();
      await reveal(t, find.byKey(const Key('display-name')));
      expect(find.widgetWithText(TextField, 'Sam Ortiz'), findsOneWidget);
      await typeIn(t, 'display-name', 'Samuel Ortiz');
      await tapOn(t, 'send-application');
      expect(api.calls, contains('apply chauffeur Samuel Ortiz 416 555 0100'));
      expect(api.calls.where((c) => c == 'partnerStatus').length, 2);
    });
  });

  group('tabs', () {
    testWidgets('each kind of partner sees their own tabs', (t) async {
      for (final (s, want) in [
        (const PartnerStatus(role: 'chauffeur', approvedKinds: {PartnerKind.chauffeur}), ['drive', 'journeys', 'documents', 'hours']),
        (const PartnerStatus(role: 'provider', approvedKinds: {PartnerKind.vehicleOwner}), ['documents', 'cars']),
        (const PartnerStatus(role: 'chauffeur', approvedKinds: {PartnerKind.ownerDriver}),
            ['drive', 'journeys', 'documents', 'cars', 'hours']),
      ]) {
        await start(t, FakeApi(userId: 'u')
          ..partner = s
          ..chauffeur = const ChauffeurMe('u', 'Sam', true, false));
        for (final tab in PartnerTab.values) {
          expect(find.byKey(Key('tab-${tab.name}')), want.contains(tab.name) ? findsOneWidget : findsNothing,
              reason: '${s.approvedKinds} ${tab.name}');
        }
      }
    });
  });

  group('documents', () {
    testWidgets('each line says where the document stands; one waiting for review cannot be sent again', (t) async {
      await start(t, FakeApi(userId: 'u')
        ..partner = PartnerStatus(role: 'customer', application: application(ApplicationStatus.submitted), documents: [
          doc('drivers_licence', 'Driver\'s licence', DocState.approved, expires: DateTime.utc(2027, 9, 1)),
          doc('vfh_licence', 'Vehicle-for-hire licence', DocState.approved, expires: DateTime.utc(2026, 12, 20)),
          doc('background_check', 'Police background check', DocState.rejected, note: 'The photo is blurred.'),
        ]));
      expect(find.text('Approved until Sep 1, 2027'), findsOneWidget);
      expect(find.text('Expires soon: Dec 20, 2026. Upload the new one.'), findsOneWidget);
      expect(find.text('Not accepted: The photo is blurred.'), findsOneWidget);
      expect(find.byKey(const Key('upload-background_check')), findsOneWidget);
    });

    test('the line for every state', () {
      final cases = {
        doc('a', 'A', DocState.missing): 'Missing',
        doc('a', 'A', DocState.pending): 'Waiting for review',
        doc('a', 'A', DocState.expired, expires: DateTime.utc(2026, 11, 1)): 'Expired on Nov 1, 2026. Upload a current one.',
        doc('a', 'A', DocState.approved, expires: DateTime.utc(2026, 12, 20), renewal: true):
            'Approved until Dec 20, 2026 · the new one is waiting for review',
        doc('a', 'A', DocState.rejected): 'Not accepted: upload it again.',
      };
      cases.forEach((d, want) => expect(documentLine(d, today), want));
    });

    testWidgets('pending and renewal-pending documents offer no upload', (t) async {
      await start(t, FakeApi(userId: 'u')
        ..partner = PartnerStatus(role: 'customer', application: application(ApplicationStatus.submitted), documents: [
          doc('drivers_licence', 'Driver\'s licence', DocState.pending, expires: DateTime.utc(2027, 9, 1)),
          doc('vfh_licence', 'VFH', DocState.approved, expires: DateTime.utc(2026, 12, 20), renewal: true),
        ]));
      expect(find.byKey(const Key('upload-drivers_licence')), findsNothing);
      expect(find.byKey(const Key('upload-vfh_licence')), findsNothing);
    });

    Future<FakeApi> openUpload(WidgetTester t) async {
      final api = FakeApi(userId: 'u')
        ..partner = PartnerStatus(role: 'customer', application: application(ApplicationStatus.submitted),
            documents: [doc('drivers_licence', 'Driver\'s licence', DocState.missing)]);
      await start(t, api);
      await t.tap(find.byKey(const Key('upload-drivers_licence')));
      await t.pumpAndSettle();
      return api;
    }

    testWidgets('a file and its expiry are sent; the list is read again', (t) async {
      final api = await openUpload(t);
      await t.tap(find.byKey(const Key('choose-file')));
      await t.tap(find.byKey(const Key('choose-expiry')));
      await t.pumpAndSettle();
      expect(find.text('Expires Jun 30, 2027'), findsOneWidget);
      await t.tap(find.byKey(const Key('send-document')));
      await t.pumpAndSettle();
      expect(api.calls, containsAllInOrder(['upload 3 jpg', 'addDocument drivers_licence u/file-1.jpg 2027-06-30']));
      expect(find.byKey(const Key('send-document')), findsNothing);
      expect(api.calls.where((c) => c == 'partnerStatus').length, 2);
    });

    testWidgets('a failed save is retried with the file already uploaded; another file is uploaded anew', (t) async {
      final api = await openUpload(t);
      await t.tap(find.byKey(const Key('choose-file')));
      await t.tap(find.byKey(const Key('choose-expiry')));
      await t.pumpAndSettle();
      api.nextError = const ApiException('Could not save the document. Try again.');
      await t.tap(find.byKey(const Key('send-document')));
      await t.pumpAndSettle();
      expect(find.text('Could not save the document. Try again.'), findsOneWidget);
      api.nextError = const ApiException('Could not save the document. Try again.');
      await t.tap(find.byKey(const Key('send-document')));
      await t.pumpAndSettle();
      expect(api.uploads, 1);
      nextFile = const PickedFile('licence-2.png', [9, 9]);
      await t.tap(find.byKey(const Key('choose-file')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('send-document')));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('upload')), ['upload 3 jpg', 'upload 2 png']);
      expect(api.calls.where((c) => c.startsWith('addDocument')), [
        'addDocument drivers_licence u/file-1.jpg 2027-06-30',
        'addDocument drivers_licence u/file-1.jpg 2027-06-30',
        'addDocument drivers_licence u/file-2.png 2027-06-30',
      ]);
    });

    testWidgets('when the database did not find the file, the next try uploads it again', (t) async {
      final api = await openUpload(t);
      await t.tap(find.byKey(const Key('choose-file')));
      await t.tap(find.byKey(const Key('choose-expiry')));
      await t.pumpAndSettle();
      api.nextError = const ApiException('The file was not uploaded. Try again.');
      await t.tap(find.byKey(const Key('send-document')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('send-document')));
      await t.pumpAndSettle();
      expect(api.uploads, 2);
    });

    testWidgets('a wrong file or no expiry date is said before anything is uploaded', (t) async {
      final api = await openUpload(t);
      await t.tap(find.byKey(const Key('send-document')));
      await t.pumpAndSettle();
      expect(find.text('Choose the file first.'), findsOneWidget);
      nextFile = const PickedFile('licence.heic', [1]);
      await t.tap(find.byKey(const Key('choose-file')));
      await t.pumpAndSettle();
      expect(find.text('Upload a JPG, PNG or PDF.'), findsOneWidget);
      nextFile = const PickedFile('licence.pdf', [1]);
      await t.tap(find.byKey(const Key('choose-file')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('send-document')));
      await t.pumpAndSettle();
      expect(find.text('Enter the expiry date shown on the document.'), findsOneWidget);
      expect(api.uploads, 0);
    });

    test('file checks', () {
      expect(documentFileProblem('a.JPEG', 10), isNull);
      expect(documentExtension('a.JPEG'), 'jpg');
      expect(documentFileProblem('a.pdf', 0), 'That file is empty. Choose another.');
      expect(documentFileProblem('a.pdf', documentMaxBytes), isNull);
      expect(documentFileProblem('a.pdf', documentMaxBytes + 1), 'Choose a file under 10 MB.');
      expect(documentFileProblem('noextension', 10), 'Upload a JPG, PNG or PDF.');
    });

    testWidgets('a car\'s documents are sent with the car', (t) async {
      final api = FakeApi(userId: 'u')
        ..partner = PartnerStatus(role: 'provider', approvedKinds: const {PartnerKind.vehicleOwner},
            vehicles: [car('1')], documents: [doc('vehicle_insurance', 'Commercial vehicle insurance', DocState.missing, car: '1')]);
      await start(t, api);
      expect(find.text('BLACK GMC YUKON DENALI · CNCG1'), findsOneWidget);
      await t.tap(find.byKey(const Key('upload-vehicle_insurance-1')));
      await t.pumpAndSettle();
      expect(find.text('For Black GMC Yukon Denali · CNCG1'), findsOneWidget);
      await t.tap(find.byKey(const Key('choose-file')));
      await t.tap(find.byKey(const Key('choose-expiry')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('send-document')));
      await t.pumpAndSettle();
      expect(api.calls, contains('addDocument vehicle_insurance u/file-1.jpg 2027-06-30 1'));
    });
  });

  group('cars', () {
    Future<FakeApi> openCars(WidgetTester t, List<PartnerVehicle> cars) async {
      final api = FakeApi(userId: 'u')
        ..partner = PartnerStatus(role: 'provider', approvedKinds: const {PartnerKind.vehicleOwner}, vehicles: cars);
      await start(t, api);
      await t.tap(find.byKey(const Key('tab-cars')));
      await t.pumpAndSettle();
      return api;
    }

    testWidgets('each car offers only what can be done with it', (t) async {
      await openCars(t, [
        car('1'),
        car('2', approved: true, driver: 'Robin Hale'),
        car('3', approved: true, invited: 'Sam Ortiz'),
      ]);
      expect(find.text('No driver yet'), findsOneWidget);
      expect(find.text('Driven by Robin Hale'), findsOneWidget);
      expect(find.text('Waiting for Sam Ortiz to answer'), findsOneWidget);
      expect(find.byKey(const Key('edit-1')), findsOneWidget);
      expect(find.byKey(const Key('edit-2')), findsNothing);
      expect(find.byKey(const Key('invite-1')), findsOneWidget);
      expect(find.byKey(const Key('invite-2')), findsNothing);
      expect(find.text('Stop the pairing'), findsOneWidget);
      expect(find.text('Cancel the invitation'), findsOneWidget);
    });

    testWidgets('inviting a chauffeur sends their email; the database\'s refusal is shown', (t) async {
      final api = await openCars(t, [car('1')]);
      await t.tap(find.byKey(const Key('invite-1')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('driver-email')), 'robin@example.test');
      api.nextError = const ApiException('Nobody with that email drives with CONCIERGE yet.');
      await t.tap(find.byKey(const Key('send-invite')));
      await t.pumpAndSettle();
      expect(api.calls, contains('inviteDriver 1 robin@example.test'));
      expect(find.text('Nobody with that email drives with CONCIERGE yet.'), findsOneWidget);
    });

    testWidgets('stopping a pairing asks first; cancelling an invitation does not', (t) async {
      final api = await openCars(t, [car('2', approved: true, driver: 'Robin Hale'), car('3', invited: 'Sam Ortiz')]);
      await t.tap(find.byKey(const Key('end-2')));
      await t.pumpAndSettle();
      expect(find.text('Stop this pairing?'), findsOneWidget);
      await t.tap(find.text('Keep'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('endPairing')), isEmpty);
      await t.tap(find.byKey(const Key('end-2')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('confirm-end')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('end-3')));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('endPairing')), ['endPairing 2', 'endPairing 3']);
      expect(find.text('Invitation cancelled.'), findsOneWidget);
    });

    testWidgets('adding a car: the year must be a number; the car is sent', (t) async {
      final api = await openCars(t, []);
      await tapOn(t, 'add-car');
      await t.enterText(find.byKey(const Key('car-make')), 'Cadillac');
      await t.enterText(find.byKey(const Key('car-model')), 'Escalade');
      await t.enterText(find.byKey(const Key('car-colour')), 'Black');
      await t.enterText(find.byKey(const Key('car-plate')), 'cncg 01');
      await t.enterText(find.byKey(const Key('car-year')), 'new');
      await tapOn(t, 'save-car');
      expect(find.text('Enter the car\'s model year.'), findsOneWidget);
      await t.enterText(find.byKey(const Key('car-year')), '2025');
      await tapOn(t, 'save-car');
      expect(api.calls, contains('partnerSaveVehicle cncg 01 2025'));
      expect(find.byKey(const Key('save-car')), findsNothing);
    });

    testWidgets('changing a car sends its id', (t) async {
      final api = await openCars(t, [car('1')]);
      await t.tap(find.byKey(const Key('edit-1')));
      await t.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Yukon Denali'), findsOneWidget);
      await tapOn(t, 'save-car');
      expect(api.calls, contains('partnerSaveVehicle CNCG1 2025'));
    });
  });

  group('hours', () {
    Future<FakeApi> openHours(WidgetTester t, List<AvailabilityWindow> saved) async {
      final api = FakeApi(userId: 'u')
        ..partner = PartnerStatus(role: 'chauffeur', approvedKinds: const {PartnerKind.chauffeur}, availability: saved)
        ..chauffeur = const ChauffeurMe('u', 'Sam', true, false);
      await start(t, api);
      await t.tap(find.byKey(const Key('tab-hours')));
      await t.pumpAndSettle();
      return api;
    }

    testWidgets('saved hours are shown; Save is off until something changes', (t) async {
      await openHours(t, const [AvailabilityWindow(5, 1080, 1440)]);
      expect(find.text('6:00 PM – midnight'), findsOneWidget);
      expect(t.widget<FilledButton>(find.byKey(const Key('save-hours'))).onPressed, isNull);
    });

    testWidgets('adding a window and saving sends every window', (t) async {
      final api = await openHours(t, const [AvailabilityWindow(5, 1080, 1440)]);
      await t.tap(find.byKey(const Key('add-6')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('add-window')));
      await t.pumpAndSettle();
      await tapOn(t, 'save-hours');
      expect(api.calls, contains('setAvailability 5:1080-1440,6:1080-1440'));
      expect(find.text('Saved.'), findsOneWidget);
    });

    testWidgets('overlapping windows are refused here, and nothing is sent', (t) async {
      final api = await openHours(t, const [AvailabilityWindow(5, 1080, 1440)]);
      await t.tap(find.byKey(const Key('add-5')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('add-window')));
      await t.pumpAndSettle();
      await tapOn(t, 'save-hours');
      expect(find.text('Two of your windows overlap on the same day.'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('setAvailability')), isEmpty);
    });

    testWidgets('removing every window sends an empty list', (t) async {
      final api = await openHours(t, const [AvailabilityWindow(5, 1080, 1440)]);
      await t.tap(find.descendant(of: find.widgetWithText(InputChip, '6:00 PM – midnight'), matching: find.byTooltip('Delete')));
      await t.pumpAndSettle();
      await tapOn(t, 'save-hours');
      expect(api.calls, contains('setAvailability '));
    });
  });

  testWidgets('an invitation to drive a car: accepting answers once and reads the account again', (t) async {
    final api = FakeApi(userId: 'u')
      ..partner = const PartnerStatus(role: 'chauffeur', approvedKinds: {PartnerKind.chauffeur},
          invitations: [PairingInvite('pr-1', 'Black GMC Yukon Denali · CNCG1', 'Lakeshore Cars Ltd.')])
      ..chauffeur = const ChauffeurMe('u', 'Sam', true, false);
    await start(t, api);
    expect(find.text('Lakeshore Cars Ltd. asks you to drive their car'), findsOneWidget);
    await t.tap(find.byKey(const Key('accept-invite-pr-1')));
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('answerPairing')), ['answerPairing pr-1 true']);
    expect(find.text('You now drive this car.'), findsOneWidget);
    expect(api.calls.where((c) => c == 'partnerStatus').length, 2);
  });
}
