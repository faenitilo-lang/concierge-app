import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_customer/screens/lost_property.dart';
import 'package:concierge_customer/screens/notices_open.dart';
import 'package:concierge_customer/screens/ride_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'customer_test.dart' show start, tapKey;

Future<FakeApi> bell(WidgetTester t, FakeApi api, {Duration? every}) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(ApiScope(api: api, child: MaterialApp(home: Scaffold(appBar: AppBar(actions: [
    NoticesBell(open: openCustomerNotice, refreshEvery: every),
  ])))));
  await t.pumpAndSettle();
  return api;
}

Badge badge(WidgetTester t) =>
    t.widget<Badge>(find.descendant(of: find.byKey(const Key('notices-bell')), matching: find.byType(Badge)));
String unread(WidgetTester t) => (t.widget(find.byKey(const Key('notices-unread'))) as Text).data!;
String tooltip(WidgetTester t) => t.widget<IconButton>(find.byKey(const Key('notices-bell'))).tooltip!;
FontWeight? weight(WidgetTester t, String title) => t.widget<Text>(find.text(title)).style?.fontWeight;

Future<void> openInbox(WidgetTester t) async {
  await t.tap(find.byKey(const Key('notices-bell')));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('the bell counts what is unread; the inbox shows the newest first and marks them read', (t) async {
    final api = FakeApi(userId: 'c')
      ..notices = [
        fakeNotice(1, title: 'Sam is confirmed', read: true),
        fakeNotice(2, title: 'Your chauffeur is on the way'),
        fakeNotice(3, title: 'Your chauffeur has arrived', body: ''),
      ];
    await bell(t, api);
    expect(badge(t).isLabelVisible, isTrue);
    expect(unread(t), '2');
    expect(tooltip(t), 'Notices, 2 unread');
    await openInbox(t);
    expect(find.text('Notices'), findsOneWidget);
    final y = [for (final id in [3, 2, 1]) t.getTopLeft(find.byKey(Key('notice-$id'))).dy];
    expect(y[0] < y[1] && y[1] < y[2], isTrue, reason: 'newest first');
    expect(weight(t, 'Your chauffeur has arrived'), FontWeight.w600);
    expect(weight(t, 'Sam is confirmed'), FontWeight.w400);
    expect(find.byKey(const Key('notice-new-3')), findsOneWidget);
    expect(find.byKey(const Key('notice-new-2')), findsOneWidget, reason: 'the new ones keep their dot while open');
    expect(find.byKey(const Key('notice-new-1')), findsNothing);
    expect(find.text('Yorkville Avenue → Union Station'), findsNWidgets(2), reason: 'an empty body is not shown');
    expect(find.descendant(of: find.byKey(const Key('notice-3')), matching: find.text('')), findsNothing);
    expect(find.text(TorontoTime.format(api.notices[2].at)), findsOneWidget);
    expect(find.text('Notices are kept for 90 days.'), findsOneWidget);
    expect(api.calls, contains('readNotices 3'));
    await t.pageBack();
    await t.pumpAndSettle();
    expect(badge(t).isLabelVisible, isFalse, reason: 'read again after the inbox closes');
    expect(tooltip(t), 'Notices');
  });

  testWidgets('nothing unread: nothing is marked', (t) async {
    final api = FakeApi(userId: 'c')..notices = [fakeNotice(1, read: true)];
    await bell(t, api);
    expect(badge(t).isLabelVisible, isFalse);
    await openInbox(t);
    expect(api.calls.where((c) => c.startsWith('readNotices')), isEmpty);
  });

  testWidgets('more than 99 reads 99+', (t) async {
    await bell(t, FakeApi(userId: 'c')..notices = [for (var i = 1; i <= 120; i++) fakeNotice(i)]);
    expect(unread(t), '99+');
    await t.pumpWidget(const SizedBox());
    await bell(t, FakeApi(userId: 'c')..notices = [for (var i = 1; i <= 99; i++) fakeNotice(i)]);
    expect(unread(t), '99');
  });

  testWidgets('the bell is read again as often as the app refreshes', (t) async {
    final api = FakeApi(userId: 'c');
    await bell(t, api, every: const Duration(minutes: 1));
    expect(badge(t).isLabelVisible, isFalse);
    api.notices = [fakeNotice(1)];
    await t.pump(const Duration(minutes: 1));
    await t.pump();
    expect(unread(t), '1');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('when the count cannot be read the bell shows none; the inbox says why and tries again', (t) async {
    final api = FakeApi(userId: 'c')..notices = [fakeNotice(1)];
    await bell(t, api, every: const Duration(minutes: 1));
    expect(unread(t), '1');
    api.nextError = const ApiException('Could not load your notices. Check your connection and try again.');
    await t.pump(const Duration(minutes: 1));
    await t.pump();
    expect(badge(t).isLabelVisible, isFalse);
    api.nextError = const ApiException('Could not load your notices. Check your connection and try again.');
    await openInbox(t);
    expect(find.text('Could not load your notices. Check your connection and try again.'), findsOneWidget);
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('notice-1')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('if marking them read fails they are still shown, and stay unread for next time', (t) async {
    final api = FakeApi(userId: 'c')
      ..notices = [fakeNotice(1)]
      ..readError = const ApiException('Could not mark your notices read.');
    await bell(t, api);
    await openInbox(t);
    expect(find.byKey(const Key('notice-1')), findsOneWidget);
    expect(find.text('Could not mark your notices read.'), findsNothing);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(unread(t), '1');
  });

  testWidgets('empty: said plainly; pulling down reads them again', (t) async {
    final api = FakeApi(userId: 'c');
    await bell(t, api);
    await openInbox(t);
    expect(find.text('Nothing yet. What happens to your rides shows here.'), findsOneWidget);
    api.notices = [fakeNotice(5, title: 'Your chauffeur is on the way')];
    t.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('no-notices')), findsNothing);
    expect(find.text('Your chauffeur is on the way'), findsOneWidget);
    expect(api.calls, contains('readNotices 5'));
  });

  testWidgets('a ride notice opens the ride; a lost property one opens Lost property', (t) async {
    final api = FakeApi(userId: 'c')
      ..details['ride-9'] = fakeDetail(id: 'ride-9')
      ..notices = [
        fakeNotice(1, rideId: 'ride-9'),
        fakeNotice(2, kind: NoticeKind.lost, title: 'Your chauffeur found it', lostId: 'lost-1', rideId: 'ride-9'),
        fakeNotice(3, title: 'Nothing to open', rideId: null),
      ];
    await bell(t, api);
    await openInbox(t);
    expect(find.descendant(of: find.byKey(const Key('notice-2')), matching: find.byIcon(Icons.work_outline)),
        findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('notice-1')), matching: find.byIcon(Icons.directions_car_outlined)),
        findsOneWidget);
    expect(t.widget<ListTile>(find.byKey(const Key('notice-3'))).onTap, isNull);
    await t.tap(find.byKey(const Key('notice-1')));
    await t.pumpAndSettle();
    expect(find.byType(RideScreen), findsOneWidget);
    expect(api.calls, contains('rideDetail ride-9'));
    await t.pageBack();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('notice-2')));
    await t.pumpAndSettle();
    expect(find.byType(LostPropertyScreen), findsOneWidget);
  });

  testWidgets('the bell is on Book and on Trips', (t) async {
    final api = await start(t);
    api.notices = [fakeNotice(1)];
    expect(find.byKey(const Key('notices-bell')), findsWidgets);
    await t.tap(find.text('Trips'));
    await t.pumpAndSettle();
    await tapKey(t, 'notices-bell');
    expect(find.text('Sam is confirmed'), findsOneWidget);
  });
}
