import 'dart:async';

import 'package:concierge_admin/app.dart';
import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const id = '00000000-0000-0000-0000-0000000000f1';
const ride = 'You have a ride still to come. Cancel it, or close your account once it is over.';

Future<FakeApi> open(WidgetTester t, {void Function(FakeApi)? setUp}) async {
  t.view.physicalSize = const Size(1400, 1300);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final api = FakeApi(userId: 'admin-1', role: 'admin')
    ..person = const Person(id, 'Morgan Hale', 'customer')
    ..personAccounts[id] = const PersonAccount(id: id, name: 'Morgan Hale');
  setUp?.call(api);
  await t.pumpWidget(AdminApp(api: api, openUrl: (_) async {}));
  await t.pumpAndSettle();
  await t.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Accounts')));
  await t.pumpAndSettle();
  return api;
}

Future<void> find_(WidgetTester t, String email) async {
  await t.enterText(find.byKey(const Key('account-email')), email);
  await t.tap(find.byKey(const Key('find-account')));
  await t.pumpAndSettle();
}

Future<void> closeWith(WidgetTester t, String reason) async {
  await t.enterText(find.byKey(const Key('close-reason')), reason);
  await t.tap(find.byKey(const Key('close-account')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('confirm-close')));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('the desk closes an account: found by email, a reason, confirmed', (t) async {
    final api = await open(t);
    await find_(t, '  leaving@example.test ');
    expect(api.calls, containsAllInOrder(['findPerson leaving@example.test', 'adminAccount $id']));
    expect(find.text('Morgan Hale'), findsOneWidget);
    expect(find.text('Role: customer'), findsOneWidget);
    await t.enterText(find.byKey(const Key('close-reason')), ' Asked by email; identity checked. ');
    await t.tap(find.byKey(const Key('close-account')));
    await t.pumpAndSettle();
    expect(find.text('Close Morgan Hale\'s account?'), findsOneWidget);
    expect(api.calls.where((c) => c.startsWith('deskCloseAccount')), isEmpty, reason: 'nothing until confirmed');
    await t.tap(find.byKey(const Key('confirm-close')));
    await t.pumpAndSettle();
    expect(api.calls, contains('deskCloseAccount $id|Asked by email; identity checked.'));
    expect(api.personAccounts[id]!.closed, isTrue);
    expect(find.text('Closed.'), findsOneWidget);
    expect(find.text('Closed Sun, Dec 6 · 10:00 AM ET.'), findsOneWidget);
    expect(find.text('No name kept'), findsOneWidget, reason: 'read again: the name is gone');
    expect(find.byKey(const Key('close-account')), findsNothing);
  });

  testWidgets('cancelling the confirmation closes nothing', (t) async {
    final api = await open(t);
    await find_(t, 'leaving@example.test');
    await t.enterText(find.byKey(const Key('close-reason')), 'Asked by email.');
    await t.tap(find.byKey(const Key('close-account')));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('deskCloseAccount')), isEmpty);
    expect(api.personAccounts[id]!.closed, isFalse);
    expect(find.byKey(const Key('close-account')), findsOneWidget);
    // Looking someone up again starts with no reason: a reason is for one person only.
    await find_(t, 'leaving@example.test');
    expect((t.widget(find.byKey(const Key('close-reason'))) as TextField).controller!.text, '');
  });

  testWidgets('nobody with that email, or a lookup that fails, is said', (t) async {
    final api = await open(t, setUp: (a) => a.person = null);
    await find_(t, 'nobody@example.test');
    expect(find.text('Nobody has signed up with that email.'), findsOneWidget);
    expect(find.byKey(const Key('account-name')), findsNothing);
    api.person = const Person(id, 'Morgan Hale', 'customer');
    await find_(t, 'leaving@example.test');
    expect(find.byKey(const Key('account-error')), findsNothing, reason: 'a new search clears the old sentence');
    expect(find.text('Morgan Hale'), findsOneWidget);
    api.nextError = const ApiException('Could not find that person. Check your connection and try again.');
    await find_(t, 'leaving@example.test');
    expect(find.text('Could not find that person. Check your connection and try again.'), findsOneWidget);
    expect(find.byKey(const Key('account-name')), findsNothing, reason: 'the earlier person is not left showing');
  });

  testWidgets('what is still to come is listed and nothing can be closed', (t) async {
    await open(t, setUp: (a) => a.personAccounts[id] = const PersonAccount(id: id, name: 'Morgan Hale',
        blockers: [ride, 'You have a stay or charter still to come. Cancel it, or close your account once it is over.']));
    await find_(t, 'leaving@example.test');
    expect(find.byKey(const Key('account-blocked')), findsOneWidget);
    expect(find.text('• $ride'), findsOneWidget);
    expect(find.byKey(const Key('blocker-1')), findsOneWidget);
    expect(find.byKey(const Key('close-account')), findsNothing);
    expect(find.byKey(const Key('close-reason')), findsNothing);
  });

  testWidgets('a desk account is not closed from here', (t) async {
    await open(t, setUp: (a) => a.personAccounts[id] = const PersonAccount(id: id, name: 'Drew Quinn', role: 'admin'));
    await find_(t, 'desk2@example.test');
    expect(find.text('This is a desk account: take the admin role away first.'), findsOneWidget);
    expect(find.byKey(const Key('close-account')), findsNothing);
  });

  testWidgets('an account already closed says when', (t) async {
    await open(t, setUp: (a) => a.personAccounts[id] =
        PersonAccount(id: id, closedAt: DateTime.utc(2026, 12, 1, 17, 30)));
    await find_(t, 'former@example.test');
    expect(find.text('No name kept'), findsOneWidget);
    expect(find.text('Closed Tue, Dec 1 · 12:30 PM ET.'), findsOneWidget);
    expect(find.byKey(const Key('close-account')), findsNothing);
  });

  testWidgets('the database\'s refusal is said, the reason stays, and it can be tried again', (t) async {
    final api = await open(t);
    await find_(t, 'leaving@example.test');
    await closeWith(t, 'no');
    expect(find.text('Say why the account is closed.'), findsOneWidget);
    expect((t.widget(find.byKey(const Key('close-reason'))) as TextField).controller!.text, 'no');
    expect(api.personAccounts[id]!.closed, isFalse);
    await closeWith(t, 'Asked by email.');
    expect(find.byKey(const Key('account-error')), findsNothing);
    expect(api.personAccounts[id]!.closed, isTrue);
  });

  testWidgets('closed meanwhile by someone else: said, not an error', (t) async {
    final api = await open(t);
    await find_(t, 'leaving@example.test');
    api.personAccounts[id] = PersonAccount(id: id, closedAt: DateTime.utc(2026, 12, 6, 15));
    await closeWith(t, 'Asked by email.');
    expect(find.text('It was already closed.'), findsOneWidget);
    expect(find.byKey(const Key('account-closed')), findsOneWidget);
  });

  testWidgets('a second tap while closing does nothing', (t) async {
    final api = await open(t);
    await find_(t, 'leaving@example.test');
    api.closeGate = Completer<void>();
    await t.enterText(find.byKey(const Key('close-reason')), 'Asked by email.');
    await t.tap(find.byKey(const Key('close-account')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirm-close')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('close-account')), warnIfMissed: false);
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing, reason: 'no second confirmation');
    await t.tap(find.byKey(const Key('find-account')), warnIfMissed: false);
    await t.pumpAndSettle();
    api.closeGate!.complete();
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('deskCloseAccount')), hasLength(1));
    expect(api.calls.where((c) => c.startsWith('findPerson')), hasLength(1));
  });
}
