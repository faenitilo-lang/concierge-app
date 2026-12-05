import 'package:concierge_admin/app.dart';
import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeApi> open(WidgetTester t, FakeApi api) async {
  t.view.physicalSize = const Size(1400, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AdminApp(api: api, openUrl: (_) async {}));
  await t.pumpAndSettle();
  await t.tap(find.text('Wallets'));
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

Future<void> type(WidgetTester t, String key, String text) async {
  final f = find.byKey(Key(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.enterText(f, text);
  await t.pumpAndSettle();
}

Future<void> answer(WidgetTester t, String text) async {
  await t.enterText(find.byKey(const Key('review-note')), text);
  await t.tap(find.byKey(const Key('confirm-note')));
  await t.pumpAndSettle();
}

String snack() =>
    (find.descendant(of: find.byType(SnackBar), matching: find.byType(Text)).evaluate().single.widget as Text).data!;

PlanPeriod month({String id = 'month-1', String status = 'due'}) =>
    PlanPeriod.fromJson(fakePeriodRow(id: id, status: status))!;

void main() {
  group('plan months', () {
    testWidgets('waiting for payment by default; who, which plan, what it costs and gives', (t) async {
      final api = desk()..deskPeriods.addAll([month(), month(id: 'month-2', status: 'paid')]);
      await open(t, api);
      expect(api.calls, contains('adminPlanPeriods true'));
      expect(find.byKey(const Key('month-month-1')), findsOneWidget);
      expect(find.byKey(const Key('month-month-2')), findsNothing);
      expect(find.text('Avery Lane · avery@example.com · Signature'), findsOneWidget);
      expect(
        find.text('Dec 5, 2026 to Jan 4, 2027 · CA\$565.00 (CA\$500.00 + CA\$65.00 tax) · gives CA\$600.00 credit'),
        findsOneWidget,
      );
      await t.tap(find.byKey(const Key('months-all')));
      await t.pumpAndSettle();
      expect(api.calls, contains('adminPlanPeriods false'));
      expect((t.widget(find.byKey(const Key('month-status-month-2'))) as Text).data, 'Paid · ref. E-TRANSFER 4411');
      expect(find.byKey(const Key('paid-month-month-2')), findsNothing, reason: 'a paid month has nothing to do');
      expect(find.byKey(const Key('void-month-month-2')), findsNothing);
    });

    testWidgets('mark paid: with the reference; the credit is said to be in the wallet', (t) async {
      final api = desk()..deskPeriods.add(month());
      await open(t, api);
      await tapKey(t, 'paid-month-month-1');
      await answer(t, 'E-TRANSFER 4411');
      expect(api.calls, contains('adminMarkPeriodPaid month-1 E-TRANSFER 4411'));
      expect(snack(), 'Marked paid. CA\$600.00 of credit is in their wallet.');
    });

    testWidgets('mark paid without a reference: the database\'s sentence', (t) async {
      final api = desk()..deskPeriods.add(month());
      await open(t, api);
      await tapKey(t, 'paid-month-month-1');
      await answer(t, '');
      expect(snack(), 'Enter the payment reference (transfer, cheque or receipt number).');
    });

    testWidgets('void: asks why; cancelling sends nothing', (t) async {
      final api = desk()..deskPeriods.add(month());
      await open(t, api);
      await tapKey(t, 'void-month-month-1');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('adminVoidPeriod')), isEmpty);
      await tapKey(t, 'void-month-month-1');
      await answer(t, 'Customer moved abroad.');
      expect(api.calls, contains('adminVoidPeriod month-1 Customer moved abroad.'));
      expect(snack(), 'Voided.');
    });

    testWidgets('nothing waiting', (t) async {
      await open(t, desk());
      expect(find.text('No months are waiting for payment.'), findsOneWidget);
    });
  });

  group('plans', () {
    testWidgets('listed with price, credit and who is on each', (t) async {
      final api = desk()
        ..deskPlans.addAll([
          PlanOffer.fromJson(fakePlanRow(subscribers: 3))!,
          PlanOffer.fromJson(fakePlanRow(id: 'plan-2', name: 'Old', active: false, subscribers: 1))!,
        ]);
      await open(t, api);
      expect(
        find.text(
          'CA\$565.00 a month (CA\$500.00 + tax) · CA\$600.00 of rides each month, usable for 60 days · '
          '2x points · 3 people on it',
        ),
        findsOneWidget,
      );
      expect(find.text('Old (not offered)'), findsOneWidget);
      expect(find.textContaining('1 person on it'), findsOneWidget);
    });

    testWidgets('a new plan: checked first in the database\'s words, then sent as typed', (t) async {
      final api = desk();
      await open(t, api);
      await tapKey(t, 'new-plan');
      await tapKey(t, 'save-plan');
      expect(find.text('Name the plan (2 to 60 characters).'), findsOneWidget);
      await type(t, 'plan-name', 'Signature');
      await type(t, 'plan-price', '500');
      await type(t, 'plan-credit', '50');
      await type(t, 'plan-days', '400');
      await tapKey(t, 'save-plan');
      expect(find.text('Plan credit lasts 30 to 365 days.'), findsOneWidget);
      await type(t, 'plan-days', '60');
      await type(t, 'plan-multiplier', '6');
      await tapKey(t, 'save-plan');
      expect(find.text('Points multiplier: 1 to 5.'), findsOneWidget);
      await type(t, 'plan-multiplier', '2');
      await tapKey(t, 'save-plan');
      expect(api.calls.where((c) => c.startsWith('adminSavePlan')), [
        'adminSavePlan name=Signature description= price_minor=50000 credit_minor=5000 credit_valid_days=60 '
            'points_multiplier=2 active=true',
      ]);
      expect(find.byKey(const Key('save-plan')), findsNothing, reason: 'the dialog closes once saved');
    });

    testWidgets('a change keeps the plan\'s id; a refusal stays in the dialog', (t) async {
      final api = desk()
        ..deskPlans.addAll([
          PlanOffer.fromJson(fakePlanRow())!,
          PlanOffer.fromJson(fakePlanRow(id: 'plan-2', name: 'Essential', price: 10000, credit: 12000))!,
        ]);
      await open(t, api);
      await tapKey(t, 'plan-plan-2');
      expect(find.textContaining('A change applies to months that start afterwards'), findsOneWidget);
      expect((t.widget(find.byKey(const Key('plan-price'))) as TextField).controller!.text, '100.00');
      await type(t, 'plan-name', 'signature');
      await tapKey(t, 'save-plan');
      expect(find.text('Another plan has that name.'), findsOneWidget);
      await type(t, 'plan-name', 'Essential');
      await tapKey(t, 'plan-active');
      await tapKey(t, 'save-plan');
      expect(api.calls.last, startsWith('adminPlans'));
      expect(
        api.calls.lastWhere((c) => c.startsWith('adminSavePlan')),
        'adminSavePlan id=plan-2 name=Essential description=Rides every month, for less. price_minor=10000 '
        'credit_minor=12000 credit_valid_days=60 points_multiplier=2 active=false',
      );
    });
  });

  group('a customer\'s wallet', () {
    testWidgets('found by email; nobody by that email says so', (t) async {
      final api = desk();
      await open(t, api);
      await type(t, 'wallet-email', 'nobody@example.com');
      await tapKey(t, 'find-wallet');
      expect(find.text('Nobody has signed up with that email yet.'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('adminWallet')), isEmpty);
    });

    testWidgets('their balance, lots and history; goodwill credit is checked, then given, then read again', (t) async {
      final api = desk()
        ..person = const Person('cust-1', 'Avery Lane', 'customer')
        ..wallets['cust-1'] = fakeWallet();
      await open(t, api);
      await type(t, 'wallet-email', ' avery@example.com ');
      await tapKey(t, 'find-wallet');
      expect(api.calls, containsAllInOrder(['findPerson avery@example.com', 'adminWallet cust-1']));
      expect(find.text('Avery Lane · CA\$75.00 credit · 1,250 points'), findsOneWidget);
      expect(find.textContaining('Sorry about the wait on Friday.: CA\$25.00 of CA\$30.00'), findsOneWidget);

      await tapKey(t, 'give-credit');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing, reason: 'cancelled: nothing was given');
      expect(api.calls.where((c) => c == 'adminWallet cust-1').length, 1);

      await tapKey(t, 'give-credit');
      await type(t, 'credit-amount', '0.50');
      await tapKey(t, 'confirm-credit');
      expect(find.text('Credit must be between \$1 and \$100,000.'), findsOneWidget);
      await type(t, 'credit-amount', '40');
      await type(t, 'credit-note', 'ok');
      await tapKey(t, 'confirm-credit');
      expect(find.text('Say what the credit is for (the customer sees this).'), findsOneWidget);
      await type(t, 'credit-note', 'The chauffeur was 20 minutes late.');
      await type(t, 'credit-days', '2000');
      await tapKey(t, 'confirm-credit');
      expect(find.text('Credit lasts 1 to 1,095 days.'), findsOneWidget);
      expect(
        api.calls.where((c) => c.startsWith('adminGrantCredit')),
        isEmpty,
        reason: 'nothing sent until it is right',
      );
      await type(t, 'credit-days', '90');
      await tapKey(t, 'confirm-credit');
      expect(api.calls.where((c) => c.startsWith('adminGrantCredit')), [
        'adminGrantCredit cust-1 4000 90d The chauffeur was 20 minutes late.',
      ]);
      expect(api.calls.last, 'adminWallet cust-1');
      expect(snack(), 'Credit given.');
    });

    testWidgets('a refusal from the database stays in the dialog', (t) async {
      final api = desk()
        ..person = const Person('cust-1', 'Avery Lane', 'customer')
        ..wallets['cust-1'] = fakeWallet();
      await open(t, api);
      await type(t, 'wallet-email', 'avery@example.com');
      await tapKey(t, 'find-wallet');
      await tapKey(t, 'give-credit');
      await type(t, 'credit-amount', '40');
      await type(t, 'credit-note', 'Late pickup.');
      api.nextError = const ApiException('That person was not found.');
      await tapKey(t, 'confirm-credit');
      expect(find.text('That person was not found.'), findsOneWidget);
      expect(find.byKey(const Key('confirm-credit')), findsOneWidget);
    });
  });
}
