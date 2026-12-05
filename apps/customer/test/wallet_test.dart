import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:concierge_customer/app.dart';
import 'package:concierge_customer/screens/ride_screen.dart';
import 'package:concierge_customer/screens/wallet_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime.utc(2026, 12, 5, 20);
const northwind = BusinessAccountSummary('acct-1', 'Northwind Capital', AccountStatus.active, true);

void phone(WidgetTester t) {
  t.view.physicalSize = const Size(1170, 2532);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

Future<FakeApi> startApp(WidgetTester t, FakeApi api) async {
  phone(t);
  await t.pumpWidget(CustomerApp(key: UniqueKey(), api: api, refreshEvery: null));
  await t.pumpAndSettle();
  return api;
}

Future<void> pumpScreen(WidgetTester t, FakeApi api, Widget screen) async {
  phone(t);
  await t.pumpWidget(
    ApiScope(
      api: api,
      child: MaterialApp(key: UniqueKey(), home: screen),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> reveal(WidgetTester t, Finder f) async {
  final list = find.byType(Scrollable).first;
  if (f.evaluate().isEmpty) {
    await t.drag(list, const Offset(0, 3000));
    await t.pumpAndSettle();
  }
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(f, 300, scrollable: list, maxScrolls: 30);
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
}

Future<void> tapKey(WidgetTester t, String key) async {
  await reveal(t, find.byKey(Key(key)));
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

Future<void> choosePlace(WidgetTester t, String field, String place) async {
  await tapKey(t, field);
  await t.enterText(find.byKey(const Key('place-search')), place);
  await t.pumpAndSettle();
  await t.tap(find.descendant(of: find.byType(ListTile), matching: find.text(place)).first);
  await t.pumpAndSettle();
}

Future<void> openWallet(WidgetTester t, FakeApi api) async {
  await startApp(t, api);
  await t.tap(find.text('Account'));
  await t.pumpAndSettle();
  await tapKey(t, 'open-wallet');
}

String snack() =>
    (find.descendant(of: find.byType(SnackBar), matching: find.byType(Text)).evaluate().single.widget as Text).data!;

/// Pickers that answer without the phone's dialogs.
({int hour, int minute})? nextTime = (hour: 8, minute: 30);
DateTime? nextDate = DateTime(2026, 12, 7);
Future<({int hour, int minute})?> fakeTime(BuildContext _) async => nextTime;
Future<DateTime?> fakeDate(BuildContext _, String _, DateTime _, DateTime _) async => nextDate;

Widget schedulesScreen() => SchedulesScreen(now: () => now, pickTime: fakeTime, pickDate: fakeDate);

void main() {
  setUp(() {
    nextTime = (hour: 8, minute: 30);
    nextDate = DateTime(2026, 12, 7);
  });

  group('wallet', () {
    testWidgets('the Account tab shows credit and points; the wallet shows each lot and the history', (t) async {
      final api = FakeApi(userId: 'c');
      await startApp(t, api);
      await t.tap(find.text('Account'));
      await t.pumpAndSettle();
      expect(find.text('CA\$75.00 credit · 1,250 points'), findsOneWidget);
      await tapKey(t, 'open-wallet');
      expect(find.byKey(const Key('credit')), findsOneWidget);
      expect(find.text('CA\$75.00'), findsOneWidget);
      expect(find.text('Use by Dec 5, 2027'), findsOneWidget, reason: 'it lasts until midnight at the start of Dec 6');
      expect(find.text('Sorry about the wait on Friday.'), findsOneWidget);
      expect(find.text('CA\$25.00 left of CA\$30.00 · Does not expire'), findsOneWidget);
      expect(find.text('1,250 points'), findsOneWidget);
      await reveal(t, find.text('Ride on Dec 4'));
      expect(find.text('-CA\$5.00'), findsOneWidget);
      expect(find.text('+120 points'), findsOneWidget);
    });

    testWidgets('points become credit in whole blocks; a retry is the same redemption', (t) async {
      final api = FakeApi(userId: 'c');
      await openWallet(t, api);
      expect(find.text('Turn 1,000 points into CA\$50.00'), findsOneWidget);

      api.nextError = const ApiException('Could not use your points. Check your connection and try again.');
      await tapKey(t, 'redeem');
      await tapKey(t, 'confirm-redeem');
      expect(snack(), 'Could not use your points. Check your connection and try again.');
      final key = api.calls.lastWhere((c) => c.startsWith('redeemPoints')).split(' ')[2];

      await tapKey(t, 'redeem');
      await tapKey(t, 'confirm-redeem');
      final sent = api.calls.where((c) => c.startsWith('redeemPoints')).toList();
      expect(sent, ['redeemPoints 1000 $key', 'redeemPoints 1000 $key'], reason: 'the same key until it works');
      expect(snack(), 'CA\$50.00 added to your wallet.');
      await reveal(t, find.byKey(const Key('credit')));
      expect(find.text('CA\$125.00'), findsOneWidget);
      await reveal(t, find.byKey(const Key('redeem-later')));
      expect(find.byKey(const Key('redeem')), findsNothing, reason: '250 points are not a whole block');
      expect(find.text('Every 500 points becomes CA\$25.00 of credit.'), findsOneWidget);
    });

    testWidgets('each redemption that worked gets a new key', (t) async {
      final api = FakeApi(userId: 'c');
      await openWallet(t, api);
      await tapKey(t, 'redeem');
      await tapKey(t, 'confirm-redeem');
      // More points arrive (a ride completed); pulling down reads the wallet again on the same screen.
      api.wallet = fakeWallet();
      await t.drag(find.byType(Scrollable).first, const Offset(0, 3000));
      await t.pumpAndSettle();
      await t.fling(find.byType(Scrollable).first, const Offset(0, 500), 1000);
      await t.pumpAndSettle();
      await tapKey(t, 'redeem');
      await tapKey(t, 'confirm-redeem');
      final keys = [for (final c in api.calls.where((c) => c.startsWith('redeemPoints'))) c.split(' ')[2]];
      expect(keys.length, 2);
      expect(keys[0], isNot(keys[1]));
      expect(snack(), 'CA\$50.00 added to your wallet.');
    });

    testWidgets('not now: nothing is sent', (t) async {
      final api = FakeApi(userId: 'c');
      await openWallet(t, api);
      await tapKey(t, 'redeem');
      await t.tap(find.text('Not now'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('redeemPoints')), isEmpty);
    });

    testWidgets('a plan: chosen at the price shown, waits for payment, ended by the customer', (t) async {
      final api = FakeApi(userId: 'c');
      await openWallet(t, api);
      await reveal(t, find.byKey(const Key('choose-plan-1')));
      expect(find.text('CA\$565.00 a month (CA\$500.00 + tax)'), findsOneWidget);
      expect(find.text('CA\$600.00 of rides each month, usable for 60 days · 2x points'), findsOneWidget);
      await tapKey(t, 'choose-plan-1');
      expect(find.textContaining('arrives once the CONCIERGE desk records your payment'), findsOneWidget);
      await tapKey(t, 'confirm-plan');
      expect(api.calls.where((c) => c.startsWith('subscribePlan')), ['subscribePlan plan-1 56500']);
      expect(snack(), 'You chose Signature.');
      await reveal(t, find.byKey(const Key('plan-status')));
      expect((t.widget(find.byKey(const Key('plan-status'))) as Text).data, startsWith('This month ('));
      expect(find.textContaining('is waiting for payment: CA\$565.00'), findsOneWidget);

      await tapKey(t, 'end-plan');
      await tapKey(t, 'confirm-end-plan');
      expect(api.calls, contains('cancelPlan'));
      expect(snack(), 'Your plan has ended.');
      await reveal(t, find.byKey(const Key('plan-status')));
      expect(find.text('Signature: Ended.'), findsOneWidget);
      expect(find.byKey(const Key('choose-plan-1')), findsOneWidget, reason: 'a plan can be chosen again');
    });

    testWidgets('a plan whose price changed is refused in the database\'s words', (t) async {
      final api = FakeApi(userId: 'c')
        ..nextError = null
        ..wallet = fakeWallet(plans: [fakePlanRow()]);
      await openWallet(t, api);
      api.nextError = const ApiException('The plan is now CA\$621.50 a month. Check it and try again.');
      await tapKey(t, 'choose-plan-1');
      await tapKey(t, 'confirm-plan');
      expect(snack(), 'The plan is now CA\$621.50 a month. Check it and try again.');
      expect(find.byKey(const Key('my-plan')), findsNothing);
    });

    testWidgets('the wallet cannot be read: it says so, with Try again', (t) async {
      final api = FakeApi(userId: 'c')..nextError = const ApiException('Could not load your wallet. Try again.');
      await pumpScreen(t, api, const Scaffold(body: WalletSection()));
      expect(find.text('Could not load your wallet. Try again.'), findsOneWidget);
      expect(find.byKey(const Key('open-schedules')), findsOneWidget, reason: 'the rest still works');
      await t.tap(find.text('Try again'));
      await t.pumpAndSettle();
      expect(find.text('CA\$75.00 credit · 1,250 points'), findsOneWidget);
    });
  });

  group('credit when booking', () {
    Future<FakeApi> priced(WidgetTester t, FakeApi api) async {
      await startApp(t, api);
      await choosePlace(t, 'pickup', 'Yorkville Avenue');
      await choosePlace(t, 'dropoff', 'Toronto Pearson, Terminal 3');
      await tapKey(t, 'see-price');
      return api;
    }

    testWidgets('off until chosen; on, the wallet pays up to the price and the rest is to pay', (t) async {
      final api = await priced(t, FakeApi(userId: 'c'));
      expect(find.text('CA\$75.00 in your wallet'), findsOneWidget);
      expect(find.byKey(const Key('to-pay')), findsNothing);
      await tapKey(t, 'use-credit');
      expect(find.text('-CA\$75.00'), findsOneWidget);
      expect(find.text('CA\$38.00'), findsOneWidget);
      expect(find.text('Book · CA\$38.00 to pay'), findsOneWidget);
      await tapKey(t, 'book');
      final book = api.calls.lastWhere((c) => c.startsWith('book '));
      expect(book, endsWith(' 11300 credit=7500'), reason: 'the price is the full total; the credit is apart');
    });

    testWidgets('credit worth more than the ride pays all of it', (t) async {
      final api = FakeApi(userId: 'c')..onQuote = (d) => fakeQuote(fare: 5000);
      await priced(t, api);
      await tapKey(t, 'use-credit');
      expect(find.text('Book · CA\$0.00 to pay'), findsOneWidget);
      await tapKey(t, 'book');
      expect(api.calls.lastWhere((c) => c.startsWith('book ')), endsWith(' 5650 credit=5650'));
    });

    testWidgets('turning credit on or off is a new booking key', (t) async {
      final api = await priced(t, FakeApi(userId: 'c'));
      api.bookError = const ApiException('Could not book. Try again.');
      await tapKey(t, 'book');
      final first = api.calls.lastWhere((c) => c.startsWith('book ')).split(' ')[1];
      await tapKey(t, 'use-credit');
      await tapKey(t, 'book');
      expect(api.calls.lastWhere((c) => c.startsWith('book ')).split(' ')[1], isNot(first));
    });

    testWidgets('the wallet changed since it was read: the refusal is shown and the key is new', (t) async {
      final api = await priced(t, FakeApi(userId: 'c'));
      await tapKey(t, 'use-credit');
      api.bookError = const ApiException('Your wallet has CA\$20.00 now. Check it and book again.');
      await tapKey(t, 'book');
      await reveal(t, find.byKey(const Key('book-error')));
      expect(find.text('Your wallet has CA\$20.00 now. Check it and book again.'), findsOneWidget);
      final first = api.calls.lastWhere((c) => c.startsWith('book ')).split(' ')[1];
      await tapKey(t, 'book');
      expect(api.calls.lastWhere((c) => c.startsWith('book ')).split(' ')[1], isNot(first));
    });

    testWidgets('never on a business account', (t) async {
      final api = FakeApi(userId: 'c')..accounts.add(northwind);
      await startApp(t, api);
      await choosePlace(t, 'pickup', 'Yorkville Avenue');
      await choosePlace(t, 'dropoff', 'Toronto Pearson, Terminal 3');
      await tapKey(t, 'bill-to');
      await t.tap(find.text('Northwind Capital').last);
      await t.pumpAndSettle();
      await tapKey(t, 'see-price');
      expect(find.byKey(const Key('use-credit')), findsNothing);
      await tapKey(t, 'book');
      expect(api.calls.lastWhere((c) => c.startsWith('book ')), endsWith(' on acct-1'));
    });

    testWidgets('priced for me first, then billed to a business account: no credit', (t) async {
      final api = FakeApi(userId: 'c')..accounts.add(northwind);
      await startApp(t, api);
      await choosePlace(t, 'pickup', 'Yorkville Avenue');
      await choosePlace(t, 'dropoff', 'Toronto Pearson, Terminal 3');
      await tapKey(t, 'see-price');
      expect(find.byKey(const Key('use-credit')), findsOneWidget);
      await tapKey(t, 'bill-to');
      await t.tap(find.text('Northwind Capital').last);
      await t.pumpAndSettle();
      await tapKey(t, 'see-price');
      expect(find.byKey(const Key('use-credit')), findsNothing);
    });

    testWidgets('no credit in the wallet: nothing to choose', (t) async {
      final api = FakeApi(userId: 'c')..nextError = null;
      api.wallet = Wallet.fromJson({
        'points': 0,
        'points_per_dollar': 1,
        'points_multiplier': 1,
        'redeem_block': 500,
        'redeem_value_minor': 2500,
        'credit_minor': 0,
        'credits': [],
        'activity': [],
        'plan': null,
        'plans': [],
      })!;
      await priced(t, api);
      expect(find.byKey(const Key('use-credit')), findsNothing);
    });

    testWidgets('a ride says what credit paid, and that a cancelled one gave it back', (t) async {
      final api = FakeApi(userId: 'c')..details['ride-1'] = fakeDetail(creditUsed: 4000);
      await pumpScreen(t, api, const RideScreen(rideId: 'ride-1'));
      expect(find.text('Wallet credit used: CA\$40.00. To pay: CA\$73.00.'), findsOneWidget);
      api.details['ride-2'] = fakeDetail(id: 'ride-2', status: RideStatus.cancelled, creditUsed: 4000);
      await pumpScreen(t, api, const RideScreen(rideId: 'ride-2'));
      expect(find.textContaining('It went back to your wallet, less any cancellation fee.'), findsOneWidget);
      api.details['ride-3'] = fakeDetail(id: 'ride-3');
      await pumpScreen(t, api, const RideScreen(rideId: 'ride-3'));
      expect(find.byKey(const Key('ride-credit')), findsNothing);
    });
  });

  group('weekly schedules', () {
    testWidgets('opened from the Account tab', (t) async {
      final api = FakeApi(userId: 'c');
      await startApp(t, api);
      await t.tap(find.text('Account'));
      await t.pumpAndSettle();
      await tapKey(t, 'open-schedules');
      expect(find.byKey(const Key('no-schedules')), findsOneWidget);
    });

    testWidgets('a schedule shows its days, price, payment, and what it booked or skipped', (t) async {
      final api = FakeApi(userId: 'c')..schedules.add(Schedule.fromJson(fakeScheduleRow())!);
      await pumpScreen(t, api, schedulesScreen());
      expect(find.text('Weekdays at 8:30 AM · Black SUV'), findsOneWidget);
      expect(find.text('From Dec 7, 2026 · CA\$113.00 a ride · Wallet credit first, then your card'), findsOneWidget);
      expect(find.textContaining(': Finding your chauffeur'), findsOneWidget);
      expect(find.textContaining('Not booked. The price went up to CA\$120.00'), findsOneWidget);
    });

    testWidgets('pause, resume, end: end asks first; an ended one has no buttons', (t) async {
      final api = FakeApi(userId: 'c')..schedules.add(Schedule.fromJson(fakeScheduleRow(priceWentUp: false))!);
      await pumpScreen(t, api, schedulesScreen());
      expect(find.byKey(const Key('reprice-sched-1')), findsNothing);
      await tapKey(t, 'pause-sched-1');
      expect(api.calls.last, 'mySchedules');
      expect(api.calls, contains('setScheduleStatus sched-1 paused'));
      expect(snack(), 'Paused. 1 ride is still booked.');
      expect((t.widget(find.byKey(const Key('schedule-status-sched-1'))) as Text).data, 'Paused');

      await tapKey(t, 'resume-sched-1');
      expect(snack(), 'Resumed. 2 rides booked.');

      await tapKey(t, 'end-sched-1');
      await t.tap(find.text('Not now'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c == 'setScheduleStatus sched-1 ended'), isEmpty);
      await tapKey(t, 'end-sched-1');
      await tapKey(t, 'confirm-end-schedule');
      expect(api.calls, contains('setScheduleStatus sched-1 ended'));
      expect(find.byKey(const Key('pause-sched-1')), findsNothing);
      expect(find.byKey(const Key('resume-sched-1')), findsNothing);
      expect(find.byKey(const Key('end-sched-1')), findsNothing);
    });

    testWidgets('a price rise: the new price is read, shown, and exactly that price is accepted', (t) async {
      final api = FakeApi(userId: 'c')
        ..schedules.add(Schedule.fromJson(fakeScheduleRow())!)
        ..onQuote = ((d) => fakeQuote(fare: 10500))
        ..repriceTotal = 11865;
      await pumpScreen(t, api, schedulesScreen());
      await tapKey(t, 'reprice-sched-1');
      expect(api.calls.where((c) => c.startsWith('quote')), ['quote black_suv trip reserve']);
      expect(find.textContaining('Each ride is now CA\$118.65 (it was CA\$113.00)'), findsOneWidget);
      await tapKey(t, 'confirm-reprice');
      expect(api.calls, contains('repriceSchedule sched-1 11865'));
      expect(snack(), 'New price accepted. 1 ride booked.');
    });

    testWidgets('the form names what is missing, in the database\'s words', (t) async {
      final api = FakeApi(userId: 'c');
      await pumpScreen(t, api, ScheduleFormScreen(now: () => now, pickTime: fakeTime, pickDate: fakeDate));
      await tapKey(t, 's-price');
      for (final p in [
        'Choose a pickup.',
        'Choose a destination.',
        'Choose at least one day.',
        'Choose the pickup time.',
        'Choose when the schedule starts (today or later).',
      ]) {
        await reveal(t, find.text(p));
        expect(find.text(p), findsOneWidget, reason: p);
      }
      expect(api.calls.where((c) => c.startsWith('quote')), isEmpty);
    });

    testWidgets('set up: priced per ride, then saved at that price; a retry keeps the key', (t) async {
      final api = FakeApi(userId: 'c');
      await pumpScreen(t, api, schedulesScreen());
      await tapKey(t, 'new-schedule');
      await choosePlace(t, 'pickup', 'Yorkville Avenue');
      await choosePlace(t, 'dropoff', 'Toronto Pearson, Terminal 3');
      await tapKey(t, 'day-1');
      await tapKey(t, 'day-3');
      await tapKey(t, 'day-5');
      await tapKey(t, 's-time');
      expect(find.text('Pickup at 8:30 AM'), findsOneWidget);
      await tapKey(t, 's-start');
      expect(find.text('Starts Dec 7, 2026'), findsOneWidget);
      await tapKey(t, 's-credit');
      await tapKey(t, 's-price');
      expect(find.text('Mon, Wed, Fri at 8:30 AM'), findsOneWidget);
      expect(find.text('Set up · CA\$113.00 a ride'), findsOneWidget);

      api.nextError = const ApiException('Could not set up the schedule. Check your connection and try again.');
      await tapKey(t, 's-save');
      expect(find.byKey(const Key('schedule-form-error')), findsOneWidget);
      await tapKey(t, 's-save');
      final saves = api.calls.where((c) => c.startsWith('saveSchedule')).toList();
      expect(saves.length, 2);
      expect(saves[0], saves[1], reason: 'same key, same price');
      expect(saves[0], endsWith(' 11300 [1, 3, 5] 08:30 2026-12-07 credit'));
      expect(snack(), 'Schedule set up. 5 rides booked for the coming week.');
    });

    testWidgets('changing anything after pricing drops the price and the key', (t) async {
      final api = FakeApi(userId: 'c');
      await pumpScreen(t, api, ScheduleFormScreen(now: () => now, pickTime: fakeTime, pickDate: fakeDate));
      await choosePlace(t, 'pickup', 'Yorkville Avenue');
      await choosePlace(t, 'dropoff', 'Union Station');
      await tapKey(t, 'day-2');
      await tapKey(t, 's-time');
      await tapKey(t, 's-start');
      await tapKey(t, 's-price');
      api.nextError = const ApiException('Could not set up the schedule. Try again.');
      await tapKey(t, 's-save');
      final first = api.calls.lastWhere((c) => c.startsWith('saveSchedule')).split(' ')[1];
      await tapKey(t, 'day-4');
      expect(find.byKey(const Key('s-save')), findsNothing, reason: 'the price was for other days');
      await tapKey(t, 's-price');
      await tapKey(t, 's-save');
      final second = api.calls.lastWhere((c) => c.startsWith('saveSchedule'));
      expect(second.split(' ')[1], isNot(first));
      expect(second, contains('[2, 4]'));
    });

    testWidgets('an end date before the start is refused before anything is sent', (t) async {
      final api = FakeApi(userId: 'c');
      await pumpScreen(t, api, ScheduleFormScreen(now: () => now, pickTime: fakeTime, pickDate: fakeDate));
      await choosePlace(t, 'pickup', 'Yorkville Avenue');
      await choosePlace(t, 'dropoff', 'Union Station');
      await tapKey(t, 'day-2');
      await tapKey(t, 's-time');
      nextDate = DateTime(2026, 12, 20);
      await tapKey(t, 's-start');
      nextDate = DateTime(2026, 12, 10);
      await tapKey(t, 's-end');
      await tapKey(t, 's-price');
      expect(find.text('The schedule must end after it starts, within a year.'), findsOneWidget);
      await tapKey(t, 's-end-clear');
      await tapKey(t, 's-price');
      expect(find.byKey(const Key('s-save')), findsOneWidget);
    });

    testWidgets('billed to a business account: no wallet credit', (t) async {
      final api = FakeApi(userId: 'c');
      await pumpScreen(
        t,
        api,
        ScheduleFormScreen(accounts: const [northwind], now: () => now, pickTime: fakeTime, pickDate: fakeDate),
      );
      await tapKey(t, 's-credit');
      await tapKey(t, 's-bill-to');
      await t.tap(find.text('Northwind Capital').last);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('s-credit')), findsNothing);
      await choosePlace(t, 'pickup', 'Yorkville Avenue');
      await choosePlace(t, 'dropoff', 'Union Station');
      await tapKey(t, 'day-6');
      await tapKey(t, 's-time');
      await tapKey(t, 's-start');
      await tapKey(t, 's-price');
      await tapKey(t, 's-save');
      final save = api.calls.lastWhere((c) => c.startsWith('saveSchedule'));
      expect(save, endsWith(' on acct-1'));
      expect(save, isNot(contains(' credit')));
    });
  });
}
