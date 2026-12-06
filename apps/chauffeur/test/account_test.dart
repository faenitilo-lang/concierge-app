import 'package:concierge_client/testing.dart';
import 'package:concierge_chauffeur/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> start(WidgetTester t, {void Function(FakeApi)? setUp}) async {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final api = FakeApi(userId: 'partner-1');
  setUp?.call(api);
  await t.pumpWidget(ChauffeurApp(api: api, refreshEvery: null, now: () => DateTime.utc(2026, 12, 5, 20)));
  await t.pumpAndSettle();
  return api;
}

Future<void> menu(WidgetTester t, String item) async {
  await t.tap(find.byKey(const Key('account-menu')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key(item)));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('the account menu: privacy and help, for partners', (t) async {
    await start(t);
    await menu(t, 'menu-help');
    expect(find.text('Privacy and help'), findsOneWidget);
    await t.scrollUntilVisible(find.byKey(const Key('support-chat')), 300);
    expect(find.text('Contact the CONCIERGE desk.'), findsOneWidget);
    expect(find.textContaining('Concierge tab'), findsNothing, reason: 'partners have no Concierge tab');
  });

  testWidgets('the account menu: a copy of my data, for partners too', (t) async {
    final api = await start(t, setUp: (a) => a.myDataRows = {'partner': {'chauffeur': {'display_name': 'Sam'}}});
    await menu(t, 'menu-help');
    await t.scrollUntilVisible(find.byKey(const Key('get-my-data')), 300);
    await t.ensureVisible(find.byKey(const Key('get-my-data')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('get-my-data')));
    await t.pumpAndSettle();
    expect(api.calls, contains('myData'));
    expect((t.widget(find.byKey(const Key('my-data'))) as SelectableText).data, contains('"display_name": "Sam"'));
  });

  testWidgets('the account menu: your details, with which name customers see', (t) async {
    final api = await start(t);
    await menu(t, 'menu-details');
    expect(api.calls, contains('myDetails'));
    expect(find.text('Your details'), findsOneWidget);
    expect(find.text(partnerNameNote), findsOneWidget);
    await t.enterText(find.byKey(const Key('details-phone')), '416 555 0100');
    await t.tap(find.byKey(const Key('details-save')));
    await t.pumpAndSettle();
    expect(api.me.phone, '416 555 0100');
  });

  testWidgets('the account menu: sign out', (t) async {
    final api = await start(t);
    await menu(t, 'menu-sign-out');
    expect(api.calls, contains('signOut'));
    expect(find.byKey(const Key('email')), findsOneWidget);
  });

  testWidgets('the account menu: closing the account, refused while a guest stay is to come', (t) async {
    final api = await start(t, setUp: (api) => api.closureBlockerList.add(
        'A guest has a stay or charter booked at one of your places. Cancel it with a reason, or close your account once it is over.'));
    await menu(t, 'menu-close');
    expect(find.byKey(const Key('close-blocked')), findsOneWidget);
    expect(find.byKey(const Key('close-account')), findsNothing);
    api.closureBlockerList.clear();
    await t.pageBack();
    await t.pumpAndSettle();
    await menu(t, 'menu-close');
    await t.tap(find.byKey(const Key('close-understand')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('close-account')));
    await t.pumpAndSettle();
    expect(api.accountClosed, isTrue);
    expect(find.byKey(const Key('email')), findsOneWidget);
  });
}
