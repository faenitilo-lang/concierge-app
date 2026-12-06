import 'dart:io';

import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

void main() {
  final status = {
    'role': 'chauffeur',
    'application': {'id': 'a', 'kind': 'owner_driver', 'status': 'changes_requested', 'display_name': 'Casey',
      'phone': '416 555 0123', 'review_note': 'Upload a recent police check.'},
    'approved_kinds': ['owner_driver', 'spaceship'],
    'documents': [
      {'doc_type': 'drivers_licence', 'label': 'Driver\'s licence (Ontario G)', 'state': 'approved', 'expires_on': '2026-12-20'},
      {'doc_type': 'background_check', 'label': 'Police background check', 'state': 'rejected', 'note': 'Too old.'},
      {'doc_type': 'vehicle_insurance', 'label': 'Commercial vehicle insurance', 'state': 'missing', 'vehicle_id': 'v1'},
      {'doc_type': 'x', 'label': 'y', 'state': 'lost'},
    ],
    'vehicles': [
      {'id': 'v1', 'category': 'executive', 'make': 'Mercedes-Benz', 'model': 'S 580', 'colour': 'Black', 'plate': 'EXEC1',
        'year': 2026, 'approved': false, 'driver_is_me': true, 'driver_name': 'Casey'},
    ],
    'invitations': [{'id': 'p1', 'vehicle': 'Black Cadillac Escalade · CNCG01', 'owner_name': 'Price Cars'}],
    'availability': [{'weekday': 6, 'start_minute': 1080, 'end_minute': 1440}, {'weekday': 9, 'start_minute': 0, 'end_minute': 60}],
  };

  test('partner status is read; what it cannot trust is dropped', () {
    final s = PartnerStatus.fromJson(status)!;
    expect(s.application!.status, ApplicationStatus.changesRequested);
    expect(s.approvedKinds, {PartnerKind.ownerDriver});
    expect(s.ownsCars, isTrue);
    expect(s.documents.length, 3);
    expect(s.personal.length, 2);
    expect(s.forVehicle('v1').single.state, DocState.missing);
    expect(s.documents[1].needsUpload, isTrue);
    expect(s.vehicles.single.line, 'Black Mercedes-Benz S 580 · EXEC1');
    expect(s.invitations.single.ownerName, 'Price Cars');
    expect(s.availability.single.label, '6:00 PM – midnight');
  });

  test('a document ending within 30 days is flagged', () {
    final d = PartnerStatus.fromJson(status)!.documents.first;
    expect(d.expiresSoon(DateTime.utc(2026, 12, 5)), isTrue);
    expect(d.expiresSoon(DateTime.utc(2026, 10, 1)), isFalse);
  });

  test('availability checks match the database\'s', () {
    const a = AvailabilityWindow(6, 1080, 1440), b = AvailabilityWindow(6, 1200, 1300), c = AvailabilityWindow(5, 1200, 1300);
    expect(availabilityProblem([a, c]), isNull);
    expect(availabilityProblem([a, b]), 'Two of your windows overlap on the same day.');
    expect(availabilityProblem([const AvailabilityWindow(1, 600, 500)]), 'Each window must end after it starts, within the day.');
    expect(AvailabilityWindow.clock(0), '12:00 AM');
    expect(AvailabilityWindow.clock(750), '12:30 PM');
  });

  test('application checks match the database\'s', () {
    expect(applicationProblem(null, '', '', ''), 'Choose how you want to work with CONCIERGE.');
    expect(applicationProblem(PartnerKind.chauffeur, 'Sam', '12', ''), 'Enter a phone number the desk can reach you on.');
    expect(applicationProblem(PartnerKind.fleet, 'Sam', '416 555 0101', ''), 'Enter your company\'s name.');
    expect(applicationProblem(PartnerKind.chauffeur, 'Sam', '+1 (416) 555-0101', ''), isNull);
    expect(applicationProblem(PartnerKind.services, 'Jordan Pike', '416 555 0101', ''), isNull,
        reason: 'a company name is optional for services');
    expect(applicationProblem(PartnerKind.services, 'Jordan Pike', '416 555 0101', 'x' * 121), 'Enter your company\'s name.');
    expect(PartnerKind.services.ownsCars, isFalse);
    expect(PartnerKind.services.drives, isFalse);
    expect(const PartnerStatus(role: 'provider', approvedKinds: {PartnerKind.services}).offersServices, isTrue);
    expect(const PartnerStatus(role: 'provider', approvedKinds: {PartnerKind.services}).ownsCars, isFalse);
    expect(applicationProblem(PartnerKind.host, 'Morgan Vale', '416 555 0110', ''), isNull,
        reason: 'a company name is optional for hosts');
    expect(PartnerKind.host.ownsCars, isFalse);
    expect(PartnerKind.host.drives, isFalse);
    expect(const PartnerStatus(role: 'provider', approvedKinds: {PartnerKind.host}).hosts, isTrue);
    expect(const PartnerStatus(role: 'provider', approvedKinds: {PartnerKind.host}).offersServices, isFalse);
  });

  group('agrees with the database', () {
    final sql = File('../../supabase/migrations/20261206100000_supply.sql').readAsStringSync() +
        File('../../supabase/migrations/20261209100000_addons.sql').readAsStringSync() +
        File('../../supabase/migrations/20261210100000_travel.sql').readAsStringSync();
    test('kinds, states and sentences', () {
      for (final k in PartnerKind.values) {
        expect(sql, contains("'${k.db}'"));
      }
      for (final s in ApplicationStatus.values) {
        expect(sql, contains("'${s.db}'"));
      }
      for (final s in DocState.values) {
        expect(sql, contains("'${s.db}'"));
      }
      for (final s in [
        'Choose how you want to work with CONCIERGE.', 'Enter the name customers will see (up to 60 characters).',
        'Enter a phone number the desk can reach you on.', "Enter your company''s name.",
        'Two of your windows overlap on the same day.', 'Each window must end after it starts, within the day.',
        'Send up to 28 time windows.', r"'^\+?[0-9 ()-]{7,20}$'",
      ]) {
        expect(sql, contains(s));
      }
    });
    test('the fields read are the fields returned', () {
      for (final k in ['role', 'application', 'approved_kinds', 'documents', 'vehicles', 'invitations', 'availability',
          'doc_type', 'label', 'state', 'expires_on', 'renewal_pending', 'note', 'driver_name', 'driver_is_me',
          'invited_name', 'owner_name', 'weekday', 'start_minute', 'end_minute', 'missing', 'file_path', 'email']) {
        expect(sql, contains("'$k'"), reason: k);
      }
    });
  });
}
