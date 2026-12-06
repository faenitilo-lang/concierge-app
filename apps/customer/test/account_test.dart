import 'dart:async';

import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_customer/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> openAccount(WidgetTester t, {void Function(FakeApi)? setUp}) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final api = FakeApi(userId: 'cust-1');
  setUp?.call(api);
  await t.pumpWidget(CustomerApp(api: api, refreshEvery: null));
  await t.pumpAndSettle();
  await t.tap(find.byIcon(Icons.person_outline));
  await t.pumpAndSettle();
  return api;
}

/// Brings a widget on screen in a lazily built list without pulling the page down.
Future<void> reveal(WidgetTester t, Finder f) async {
  final list = find.byType(Scrollable).first;
  for (var i = 0; i < 40 && f.evaluate().isEmpty; i++) {
    final p = t.state<ScrollableState>(list).position;
    if (p.pixels >= p.maxScrollExtent) break;
    p.jumpTo((p.pixels + 300).clamp(p.minScrollExtent, p.maxScrollExtent));
    await t.pump();
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
}

Future<void> tapKey(WidgetTester t, String key) async {
  await reveal(t, find.byKey(Key(key)));
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

Future<void> help(WidgetTester t, SupportConfig s) async {
  // Tall enough that the whole help list is built (it grows with each kind of data kept).
  t.view.physicalSize = const Size(1170, 9000);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(home: HelpScreen(support: s)));
  await t.pumpAndSettle();
}

void main() {
  group('closing the account', () {
    testWidgets('what happens is said; nothing is sent until it is understood; then the sign-in shows', (t) async {
      final api = await openAccount(t);
      await tapKey(t, 'open-close-account');
      expect(api.calls, contains('closureBlockers'));
      for (final s in closingSentences) {
        expect(find.text('• $s'), findsOneWidget);
      }
      await t.tap(find.byKey(const Key('close-account')));
      await t.pumpAndSettle();
      expect(api.calls, isNot(contains('deleteMyAccount')), reason: 'not until confirmed');
      await t.tap(find.byKey(const Key('close-understand')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('close-account')));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c == 'deleteMyAccount'), hasLength(1));
      expect(api.accountClosed, isTrue);
      expect(find.byKey(const Key('email')), findsOneWidget, reason: 'back to signing in');
      expect(find.byKey(const Key('close-account')), findsNothing);
    });

    testWidgets('what is still to come is said first, and nothing can be closed', (t) async {
      final api = await openAccount(t, setUp: (api) => api.closureBlockerList.addAll([
            'You have a ride still to come. Cancel it, or close your account once it is over.',
            'You are the only admin of a business account. Add another admin, or ask the desk to close it.',
          ]));
      await tapKey(t, 'open-close-account');
      expect(find.byKey(const Key('close-blocked')), findsOneWidget);
      expect(find.text('• You have a ride still to come. Cancel it, or close your account once it is over.'),
          findsOneWidget);
      expect(find.textContaining('only admin of a business account'), findsOneWidget);
      expect(find.byKey(const Key('close-account')), findsNothing);
      expect(find.byKey(const Key('close-understand')), findsNothing);
      expect(api.calls, isNot(contains('deleteMyAccount')));
    });

    testWidgets('a refusal is said and what stops it is read again; a failure can be tried again', (t) async {
      final api = await openAccount(t);
      await tapKey(t, 'open-close-account');
      await t.tap(find.byKey(const Key('close-understand')));
      await t.pumpAndSettle();
      api.nextError = const ApiException('Your account could not be closed just now. Try again.');
      await t.tap(find.byKey(const Key('close-account')));
      await t.pumpAndSettle();
      expect(find.text('Your account could not be closed just now. Try again.'), findsOneWidget);
      expect(find.byKey(const Key('close-account')), findsOneWidget, reason: 'still here, signed in');
      expect(api.accountClosed, isFalse);

      // Meanwhile a ride was booked on another phone: the database refuses, and the page says why.
      api.closureBlockerList.add('You have a ride still to come. Cancel it, or close your account once it is over.');
      await t.tap(find.byKey(const Key('close-account')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('close-error')), findsOneWidget);
      expect(find.byKey(const Key('close-blocked')), findsOneWidget, reason: 'read again');
      expect(api.calls.where((c) => c == 'closureBlockers'), hasLength(3));
    });

    testWidgets('when what stops it cannot be read, Try again', (t) async {
      final api = await openAccount(t);
      api.nextError = const ApiException('Could not check your account. Check your connection and try again.');
      await tapKey(t, 'open-close-account');
      expect(find.text('Could not check your account. Check your connection and try again.'), findsOneWidget);
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('close-understand')), findsOneWidget);
    });
  });

  group('privacy, terms and help', () {
    testWidgets('opened from the Account page', (t) async {
      await openAccount(t);
      await tapKey(t, 'open-help');
      expect(find.text('Privacy and help'), findsOneWidget);
    });

    testWidgets('what is kept and why; nothing made up when no address is given', (t) async {
      await help(t, const SupportConfig());
      for (final (what, why) in dataCollected) {
        expect(find.text(what), findsOneWidget);
        expect(find.text(why), findsOneWidget);
      }
      expect(find.byKey(const Key('privacy-url')), findsNothing);
      expect(find.byKey(const Key('terms-url')), findsNothing);
      expect(find.textContaining('The terms of service are being written.'), findsOneWidget);
      expect(find.byKey(const Key('support-email')), findsNothing);
      expect(find.text('Ask the desk in the Concierge tab of the CONCIERGE app.'), findsOneWidget);
      expect(find.text('In an emergency, call 911.'), findsOneWidget);
    });

    testWidgets('the addresses given at build time are shown, and the email can be copied', (t) async {
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      await help(t, const SupportConfig(email: 'help@example.com', privacyUrl: 'https://example.com/privacy',
          termsUrl: 'https://example.com/terms'));
      expect(find.text('Write to us: help@example.com'), findsOneWidget);
      expect(find.text('Full privacy policy: https://example.com/privacy'), findsOneWidget);
      expect(find.text('Terms of service: https://example.com/terms'), findsOneWidget);
      expect(find.textContaining('being written'), findsNothing);
      await t.tap(find.byKey(const Key('copy-email')));
      await t.pumpAndSettle();
      expect(copied, 'help@example.com');
      expect(find.text('Copied.'), findsOneWidget);
    });

    testWidgets('a copy of my data: read from the database, shown and copied', (t) async {
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      final api = await openAccount(t, setUp: (a) => a.myDataRows = {
            'account': {'email': 'avery@example.test', 'name': 'Avery Lane'},
            'rides': [{'id': 'r1'}],
          });
      await tapKey(t, 'open-help');
      await tapKey(t, 'get-my-data');
      expect(api.calls.where((c) => c == 'myData'), hasLength(1));
      expect(find.text('A copy of my data'), findsOneWidget);
      final shown = (t.widget(find.byKey(const Key('my-data'))) as SelectableText).data!;
      expect(shown, contains('"name": "Avery Lane"'));
      expect(shown, contains('\n  "rides": [\n'), reason: 'indented, to read');
      await t.tap(find.byKey(const Key('copy-data')));
      await t.pumpAndSettle();
      expect(copied, shown);
      expect(find.text('Copied.'), findsOneWidget);
    });

    testWidgets('a copy of my data that cannot be read: said, and Try again', (t) async {
      final api = await openAccount(t);
      await tapKey(t, 'open-help');
      api.nextError = const ApiException('Could not get a copy of your data. Try again.');
      await tapKey(t, 'get-my-data');
      expect(find.text('Could not get a copy of your data. Try again.'), findsOneWidget);
      expect(find.byKey(const Key('copy-data')), findsNothing);
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('my-data')), findsOneWidget);
      expect(find.byKey(const Key('copy-data')), findsOneWidget);
      expect(api.calls.where((c) => c == 'myData'), hasLength(2));
    });

    testWidgets('your details: the name and phone are saved, tidied by the database', (t) async {
      final api = await openAccount(t);
      await tapKey(t, 'open-details');
      expect(api.calls, contains('myDetails'));
      expect(find.text('Your details'), findsOneWidget);
      expect((t.widget(find.byKey(const Key('details-name'))) as TextField).controller!.text, 'Avery Lane');
      expect((t.widget(find.byKey(const Key('details-phone'))) as TextField).controller!.text, '');
      expect(find.text('avery@example.test'), findsOneWidget);
      await t.enterText(find.byKey(const Key('details-name')), '  Avery   Lane-Moss ');
      await t.enterText(find.byKey(const Key('details-phone')), ' +1 416 555 0100 ');
      await tapKey(t, 'details-save');
      expect(api.calls, contains('updateMyDetails   Avery   Lane-Moss | +1 416 555 0100 '));
      expect(api.me.name, 'Avery Lane-Moss');
      expect((t.widget(find.byKey(const Key('details-name'))) as TextField).controller!.text, 'Avery Lane-Moss');
      expect((t.widget(find.byKey(const Key('details-phone'))) as TextField).controller!.text, '+1 416 555 0100');
      expect(find.text('Saved.'), findsOneWidget);
      expect(find.byKey(const Key('details-error')), findsNothing);
    });

    testWidgets('your details: a refusal is said in the database\'s words and what was typed stays', (t) async {
      final api = await openAccount(t);
      await tapKey(t, 'open-details');
      await t.enterText(find.byKey(const Key('details-name')), '   ');
      await tapKey(t, 'details-save');
      expect(find.text('Type your name.'), findsOneWidget);
      expect(find.byKey(const Key('details-error')), findsOneWidget);
      expect(find.text('Saved.'), findsNothing);
      expect(api.me.name, 'Avery Lane');
      expect((t.widget(find.byKey(const Key('details-name'))) as TextField).controller!.text, '   ');
      // Saving again works and clears the sentence.
      await t.enterText(find.byKey(const Key('details-name')), 'Avery');
      await tapKey(t, 'details-save');
      expect(find.byKey(const Key('details-error')), findsNothing);
      expect(api.me.name, 'Avery');
    });

    testWidgets('your details: a second tap while saving does nothing', (t) async {
      final api = await openAccount(t);
      await tapKey(t, 'open-details');
      api.detailsGate = Completer<void>();
      await t.tap(find.byKey(const Key('details-save')));
      await t.pump();
      expect(find.text('Saving…'), findsOneWidget);
      await t.tap(find.byKey(const Key('details-save')), warnIfMissed: false);
      await t.pump();
      api.detailsGate!.complete();
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('updateMyDetails')), hasLength(1));
      expect(find.text('Save'), findsOneWidget);
    });

    testWidgets('your details: details that cannot be read are said, with Try again', (t) async {
      final api = await openAccount(t);
      await reveal(t, find.byKey(const Key('open-details')));
      api.nextError = const ApiException('Could not load. Check your connection and try again.');
      await tapKey(t, 'open-details');
      expect(find.text('Could not load. Check your connection and try again.'), findsOneWidget);
      expect(find.byKey(const Key('details-name')), findsNothing);
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('details-name')), findsOneWidget);
      expect(api.calls.where((c) => c == 'myDetails'), hasLength(2));
    });

    testWidgets('your details: changing the email sends a link; the old one works until it is opened', (t) async {
      final api = await openAccount(t);
      await tapKey(t, 'open-details');
      await t.enterText(find.byKey(const Key('new-email')), 'not an email');
      await tapKey(t, 'change-email');
      expect(find.text('That email address does not look right.'), findsOneWidget);
      await t.enterText(find.byKey(const Key('new-email')), ' AVERY@example.test ');
      await tapKey(t, 'change-email');
      expect(find.text('That is already your email address.'), findsOneWidget);
      expect(api.emailChanges, isEmpty);
      await t.enterText(find.byKey(const Key('new-email')), ' avery.new@example.test ');
      await tapKey(t, 'change-email');
      expect(api.emailChanges, ['avery.new@example.test']);
      expect(find.byKey(const Key('email-error')), findsNothing);
      expect(
          find.text('We sent a confirmation link to avery.new@example.test and one to avery@example.test. Your email '
              'changes once both are opened; until then, sign in with avery@example.test.'),
          findsOneWidget);
      expect((t.widget(find.byKey(const Key('new-email'))) as TextField).controller!.text, '');
      expect((t.widget(find.byKey(const Key('details-email'))) as Text).data, 'avery@example.test');
      expect(find.text('Change email'), findsOneWidget, reason: 'ready to send again');
      // A new attempt replaces the earlier answer.
      await t.enterText(find.byKey(const Key('new-email')), 'nope');
      await tapKey(t, 'change-email');
      expect(find.byKey(const Key('email-sent')), findsNothing);
      expect(find.byKey(const Key('email-error')), findsOneWidget);
    });

    testWidgets('your details: an email change refused is said, and a second tap meanwhile does nothing', (t) async {
      final api = await openAccount(t);
      await tapKey(t, 'open-details');
      await t.enterText(find.byKey(const Key('new-email')), 'taken@example.test');
      api.detailsGate = Completer<void>();
      api.nextError = const ApiException('Another account uses that email address.');
      await reveal(t, find.byKey(const Key('change-email')));
      await t.tap(find.byKey(const Key('change-email')));
      await t.pump();
      expect(find.text('Sending…'), findsOneWidget);
      await t.tap(find.byKey(const Key('change-email')), warnIfMissed: false);
      await t.pump();
      api.detailsGate!.complete();
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('changeEmail')), hasLength(1));
      expect(find.text('Another account uses that email address.'), findsOneWidget);
      expect(find.byKey(const Key('email-sent')), findsNothing);
      expect((t.widget(find.byKey(const Key('new-email'))) as TextField).controller!.text, 'taken@example.test');
      expect(find.text('Change email'), findsOneWidget);
    });

    test('an email is checked before it is sent', () {
      expect(emailProblem('a@b.ca', 'x@y.ca'), isNull);
      expect(emailProblem(' a@b.ca ', null), isNull);
      expect(emailProblem('a@b', null), 'That email address does not look right.');
      expect(emailProblem('a b@c.ca', null), 'That email address does not look right.');
      expect(emailProblem('@c.ca', null), 'That email address does not look right.');
      expect(emailProblem('A@B.ca', 'a@b.CA'), 'That is already your email address.');
    });

    test('only an email address and https links are shown', () {
      const bad = SupportConfig(email: 'help at example', privacyUrl: 'http://example.com/p', termsUrl: 'https://');
      expect(bad.shownEmail, isNull);
      expect(bad.shownPrivacy, isNull);
      expect(bad.shownTerms, isNull);
      expect(const SupportConfig(email: 'a b@example.com').shownEmail, isNull);
      expect(const SupportConfig(termsUrl: 'https://x.ca').shownTerms, 'https://x.ca');
    });
  });
}
