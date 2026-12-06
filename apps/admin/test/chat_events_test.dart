import 'package:concierge_admin/app.dart';
import 'package:concierge_admin/events_page.dart';
import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> open(WidgetTester t, FakeApi api, String page) async {
  t.view.physicalSize = const Size(1400, 1100);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AdminApp(api: api, openUrl: (_) async {}));
  await t.pumpAndSettle();
  await t.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text(page)));
  await t.pumpAndSettle();
  return api;
}

FakeApi desk() => FakeApi(userId: 'a', role: 'admin');

Future<void> tapKey(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> typeIn(WidgetTester t, String key, String text) async {
  final f = find.byKey(Key(key));
  await t.ensureVisible(f);
  await t.enterText(f, text);
  await t.pumpAndSettle();
}

String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;

String snack() =>
    (find.descendant(of: find.byType(SnackBar), matching: find.byType(Text)).evaluate().single.widget as Text).data!;

Map<String, Object?> line(int seq, String sender, String body, {String? author, Object? suggestion}) => {
      'id': 'm$seq',
      'seq': seq,
      'sender': sender,
      'body': body,
      'author': author,
      'suggestion': suggestion,
      'created_at': DateTime.utc(2026, 12, 6, 20, seq).toIso8601String(),
    };

/// Two conversations: Avery waiting for a person, Jordan with the concierge.
FakeApi withChats() {
  final api = desk();
  final waiting = DateTime.utc(2026, 12, 6, 20, 5);
  api.deskThreadRows.addAll([
    {
      'id': 't1', 'with_desk': true, 'waiting_since': waiting.toIso8601String(),
      'last_message_at': waiting.toIso8601String(), 'customer_name': 'Avery Stone', 'customer_email': 'avery@example.com',
      'last': line(3, 'system', 'You asked for a person. Someone at the desk answers here.'),
    },
    {
      'id': 't2', 'with_desk': false, 'waiting_since': null, 'last_message_at': waiting.toIso8601String(),
      'customer_name': null, 'customer_email': 'jordan@example.com',
      'last': line(2, 'concierge', 'Here is a ride for you.'),
    },
  ]);
  api.deskChatRows['t1'] = {
    'id': 't1', 'with_desk': true, 'waiting_since': waiting.toIso8601String(), 'customer_name': 'Avery Stone',
    'customer_email': 'avery@example.com',
    'messages': [
      line(1, 'customer', 'A car to the Warehouse on Tuesday?'),
      line(2, 'concierge', 'I have prepared one.', suggestion: {'kind': 'ride', 'event_id': null}),
      line(3, 'system', 'You asked for a person. Someone at the desk answers here.'),
    ],
  };
  return api;
}

void main() {
  group('chat', () {
    testWidgets('the waiting conversations by default, with who and the last line; All shows the rest', (t) async {
      final api = await open(t, withChats(), 'Chat');
      expect(api.calls, contains('adminChats true'));
      expect(find.byKey(const Key('thread-t1')), findsOneWidget);
      expect(find.byKey(const Key('thread-t2')), findsNothing);
      expect(find.text('Avery Stone'), findsOneWidget);
      expect(text(t, 'thread-state-t1'), startsWith('Waiting for a person since Sun, Dec 6 · 3:05 PM ET'));
      expect(find.text('You asked for a person. Someone at the desk answers here.'), findsOneWidget,
          reason: 'a system line has no sender');
      await t.tap(find.byKey(const Key('chats-all')));
      await t.pumpAndSettle();
      expect(api.calls.last, 'adminChats false');
      expect(find.text('jordan@example.com'), findsOneWidget, reason: 'the email when there is no name');
      expect(text(t, 'thread-state-t2'), 'The concierge is answering');
      expect(find.text('Concierge: Here is a ride for you.'), findsOneWidget);
    });

    testWidgets('nobody waiting', (t) async {
      await open(t, desk(), 'Chat');
      expect(text(t, 'no-chats'), 'Nobody is waiting for a person.');
      await t.tap(find.byKey(const Key('chats-all')));
      await t.pumpAndSettle();
      expect(text(t, 'no-chats'), 'No conversations yet.');
    });

    testWidgets('a reply takes the conversation; handing back gives it to the concierge again', (t) async {
      final api = await open(t, withChats(), 'Chat');
      await t.tap(find.byKey(const Key('thread-t1')));
      await t.pumpAndSettle();
      expect(find.text('A car to the Warehouse on Tuesday?'), findsOneWidget);
      expect(find.text('Customer · Sun, Dec 6 · 3:01 PM ET'), findsOneWidget);
      expect(text(t, 'offered-m2'), 'Offered to the customer: Open the ride');
      expect(text(t, 'chat-state'), startsWith('Waiting for a person'));

      // Nothing typed: nothing sent.
      await tapKey(t, 'desk-send');
      expect(api.calls.where((c) => c.startsWith('adminChatReply')), isEmpty);

      // A lost answer is retried with the same key; the reply is then on screen and the box is empty.
      api.nextError = const ApiException('Could not send the reply. Check your connection and try again.');
      await typeIn(t, 'desk-reply', 'Morgan here. Yes, at what time?');
      await tapKey(t, 'desk-send');
      expect(text(t, 'reply-error'), 'Could not send the reply. Check your connection and try again.');
      await tapKey(t, 'desk-send');
      final sent = [for (final c in api.calls) if (c.startsWith('adminChatReply')) c.split(' ')[2]];
      expect(sent, hasLength(2));
      expect(sent[1], sent[0]);
      expect(find.byKey(const Key('reply-error')), findsNothing);
      expect(find.text('Morgan here. Yes, at what time?'), findsOneWidget);
      expect(find.textContaining('Morgan at the desk'), findsOneWidget);
      expect(t.widget<TextField>(find.byKey(const Key('desk-reply'))).controller!.text, isEmpty);
      expect(text(t, 'chat-state'), 'With the desk: answered');

      // The same words again are a new reply.
      await typeIn(t, 'desk-reply', 'Morgan here. Yes, at what time?');
      await tapKey(t, 'desk-send');
      final keys = [for (final c in api.calls) if (c.startsWith('adminChatReply')) c.split(' ')[2]];
      expect(keys.last, isNot(keys.first));

      await tapKey(t, 'release-chat');
      expect(api.calls, contains('adminReleaseChat t1'));
      expect(text(t, 'chat-state'), 'The concierge is answering');
      expect(find.text('The concierge answers here again. Ask for a person any time.'), findsOneWidget);
      expect(find.byKey(const Key('release-chat')), findsNothing);

      await t.pageBack();
      await t.pumpAndSettle();
      expect(text(t, 'no-chats'), 'Nobody is waiting for a person.', reason: 'the list is read again');
    });

    testWidgets('a refused hand-back is said', (t) async {
      final api = await open(t, withChats(), 'Chat');
      await t.tap(find.byKey(const Key('thread-t1')));
      await t.pumpAndSettle();
      api.nextError = const ApiException('This is for admins.');
      await tapKey(t, 'release-chat');
      expect(text(t, 'reply-error'), 'This is for admins.');
      expect(find.byKey(const Key('release-chat')), findsOneWidget);
    });

    testWidgets('a conversation that cannot be read offers Try again; Refresh reads it again', (t) async {
      final api = await open(t, withChats(), 'Chat');
      api.nextError = const ApiException('Could not load. Check your connection and try again.');
      await t.tap(find.byKey(const Key('thread-t1')));
      await t.pumpAndSettle();
      expect(find.text('Could not load. Check your connection and try again.'), findsOneWidget);
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(find.text('A car to the Warehouse on Tuesday?'), findsOneWidget);
      (api.deskChatRows['t1']!['messages'] as List).add(line(9, 'customer', 'Hello?'));
      await tapKey(t, 'refresh-chat');
      expect(find.text('Hello?'), findsOneWidget);
    });

    testWidgets('Refresh reads the list again', (t) async {
      final api = await open(t, desk(), 'Chat');
      api.deskThreadRows.addAll(withChats().deskThreadRows);
      await tapKey(t, 'refresh-chats');
      expect(find.byKey(const Key('thread-t1')), findsOneWidget);
    });
  });

  group('events', () {
    testWidgets('each event with its place, time, link and linked rides; none yet', (t) async {
      final api = desk()
        ..deskEventRows.addAll([
          fakeEventRow(startsAt: DateTime.utc(2026, 12, 9, 3), linkedRides: 2),
          fakeEventRow(id: 'event-2', title: 'Taken Down Night', startsAt: DateTime.utc(2026, 12, 12, 3), active: false,
              linkedRides: 1),
          fakeEventRow(id: 'event-3', title: 'Quiet Night', startsAt: DateTime.utc(2026, 12, 19, 3), linkedRides: 0),
        ]);
      await open(t, api, 'Events');
      expect(find.text('Winter Warehouse Night'), findsOneWidget);
      expect(find.text('The Warehouse · 132 Queens Quay E, Toronto'), findsNWidgets(3));
      expect(find.text('Tue, Dec 8 · 10:00 PM ET to Wed, Dec 9 · 3:00 AM ET'), findsOneWidget);
      expect(text(t, 'event-state-event-1'), '2 rides still to come are linked');
      expect(text(t, 'event-state-event-2'), 'Taken down: customers do not see it · 1 ride still to come is linked');
      expect(text(t, 'event-state-event-3'), 'No ride linked');
      expect(find.text('https://example.com/events/winter'), findsNWidgets(3));
    });

    testWidgets('no events yet', (t) async {
      await open(t, desk(), 'Events');
      expect(find.byKey(const Key('no-events')), findsOneWidget);
    });

    testWidgets('adding an event: checked first, typed in Toronto time, saved as instants', (t) async {
      final api = await open(t, desk(), 'Events');
      await tapKey(t, 'add-event');
      expect(find.byKey(const Key('linked-warning')), findsNothing);
      await tapKey(t, 'save-event');
      expect(text(t, 'event-error'), 'Type the date as 2026-12-31, the time as 22:00 and the length in hours.');

      await typeIn(t, 'event-date', '2026-12-31');
      await typeIn(t, 'event-time', '22:00');
      await tapKey(t, 'save-event');
      expect(text(t, 'event-error'), 'Give the event a title (3 to 120 characters).');
      await typeIn(t, 'event-title-field', 'New Year at the Warehouse');
      await tapKey(t, 'save-event');
      expect(text(t, 'event-error'), 'Name the venue (2 to 120 characters).');
      await typeIn(t, 'event-venue', 'The Warehouse');
      await tapKey(t, 'save-event');
      expect(text(t, 'event-error'), 'Choose where the event is.');

      await tapKey(t, 'event-sample');
      await t.tap(find.byKey(const Key('sample-Union Station')));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byKey(const Key('event-venue'))).controller!.text, 'The Warehouse',
          reason: 'a venue already typed is kept');
      expect(t.widget<TextField>(find.byKey(const Key('event-address'))).controller!.text, isNotEmpty);
      await typeIn(t, 'event-address', '132 Queens Quay E, Toronto');
      await typeIn(t, 'event-lat', '43.644');
      await typeIn(t, 'event-lng', '-179.3667');
      await typeIn(t, 'event-lat', '90.5');
      await tapKey(t, 'save-event');
      expect(text(t, 'event-error'), 'Choose where the event is.', reason: 'no such latitude');
      await typeIn(t, 'event-lat', '43.644');
      await typeIn(t, 'event-lng', '-180.5');
      await tapKey(t, 'save-event');
      expect(text(t, 'event-error'), 'Choose where the event is.', reason: 'no such longitude');
      await typeIn(t, 'event-lng', '-79.3667');
      await typeIn(t, 'event-url', 'http://example.com');
      await tapKey(t, 'save-event');
      expect(text(t, 'event-error'), 'The link starts with https:// (or leave it empty).');
      await typeIn(t, 'event-url', '');
      expect(api.calls.where((c) => c.startsWith('adminSaveEvent')), isEmpty, reason: 'nothing sent until right');

      await tapKey(t, 'save-event');
      expect(api.calls.lastWhere((c) => c.startsWith('adminSaveEvent')), 'adminSaveEvent title=New Year at the Warehouse venue=The Warehouse '
          'starts_at=2027-01-01T03:00:00.000Z ends_at=2027-01-01T08:00:00.000Z url=null active=true');
      final saved = api.deskEventRows.single;
      expect(saved['place'], {'label': 'The Warehouse', 'address': '132 Queens Quay E, Toronto', 'lat': 43.644,
          'lng': -79.3667});
      expect(snack(), 'Saved.');
      expect(find.text('New Year at the Warehouse'), findsOneWidget, reason: 'the list is read again');
    });

    testWidgets('changing an event with rides: warned, prefilled, flagged count said', (t) async {
      final api = desk()
        ..eventFlagged = 2
        ..deskEventRows.add(fakeEventRow(startsAt: DateTime.utc(2026, 12, 9, 3), length: const Duration(hours: 4, minutes: 30),
            linkedRides: 2));
      await open(t, api, 'Events');
      await tapKey(t, 'edit-event-event-1');
      expect(text(t, 'linked-warning'), startsWith('2 rides still to come are linked. Changing the time'));
      String field(String k) => t.widget<TextField>(find.byKey(Key(k))).controller!.text;
      expect(field('event-title-field'), 'Winter Warehouse Night');
      expect(field('event-date'), '2026-12-08');
      expect(field('event-time'), '22:00');
      expect(field('event-hours'), '4.5');
      expect(field('event-lat'), '43.644');
      expect(field('event-url'), 'https://example.com/events/winter');

      await typeIn(t, 'event-time', '23:00');
      await tapKey(t, 'event-active');
      await tapKey(t, 'save-event');
      expect(api.calls.lastWhere((c) => c.startsWith('adminSaveEvent')), 'adminSaveEvent id=event-1 title=Winter Warehouse Night venue=The Warehouse '
          'starts_at=2026-12-09T04:00:00.000Z ends_at=2026-12-09T08:30:00.000Z '
          'url=https://example.com/events/winter active=false');
      expect(snack(), 'Saved. 2 linked rides are flagged for their customers to review.');
      expect(text(t, 'event-state-event-1'), startsWith('Taken down'));
    });

    testWidgets('a refusal from the database is shown and the form kept', (t) async {
      final api = desk()..deskEventRows.add(fakeEventRow(startsAt: DateTime.utc(2026, 12, 9, 3)));
      await open(t, api, 'Events');
      await tapKey(t, 'edit-event-event-1');
      api.nextError = const ApiException('That event was not found.');
      await tapKey(t, 'save-event');
      expect(text(t, 'event-error'), 'That event was not found.');
      expect(find.byKey(const Key('save-event')), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing, reason: 'nothing was saved');
    });
  });

  group('event times', () {
    test('typed in Toronto, kept as instants', () {
      final w = eventTimes(' 2026-07-01 ', '9:30', '2.25');
      expect(w.problem, isNull);
      expect(w.starts, DateTime.utc(2026, 7, 1, 13, 30));
      expect(w.ends, DateTime.utc(2026, 7, 1, 15, 45));
      expect(eventTimes('2026-12-31', '23:59', '72').ends, DateTime.utc(2027, 1, 4, 4, 59));
    });

    test('what cannot be read', () {
      const bad = 'Type the date as 2026-12-31, the time as 22:00 and the length in hours.';
      for (final (d, tm, h) in [
        ('2026-02-30', '22:00', '5'),
        ('2026-13-01', '22:00', '5'),
        ('26-12-31', '22:00', '5'),
        ('on 2026-12-31', '22:00', '5'),
        ('2026-12-31 at', '22:00', '5'),
        ('2026-12-31', '24:00', '5'),
        ('2026-12-31', '22:60', '5'),
        ('2026-12-31', '10pm', '5'),
        ('2026-12-31', '22:00', 'five'),
      ]) {
        expect(eventTimes(d, tm, h).problem, bad, reason: '$d $tm $h');
      }
      for (final h in ['0', '-1', '72.1', '0.001']) {
        expect(eventTimes('2026-12-31', '22:00', h).problem, 'The length is in hours, up to 72.', reason: h);
      }
      expect(eventTimes('2026-12-31', '22:00', '0.02').problem, isNull, reason: 'one minute');
      expect(eventTimes('2027-03-14', '2:30', '4').problem,
          'That time does not exist in Toronto (the clocks go forward).');
    });

    test('sentences', () {
      expect(linkedSentence(0), 'No ride linked');
      expect(linkedSentence(1), '1 ride still to come is linked');
      expect(linkedSentence(3), '3 rides still to come are linked');
      expect(savedSentence(0), 'Saved.');
      expect(savedSentence(1), 'Saved. 1 linked ride is flagged for its customer to review.');
      expect(savedSentence(4), 'Saved. 4 linked rides are flagged for their customers to review.');
    });
  });
}
