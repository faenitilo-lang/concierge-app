import 'package:concierge_admin/app.dart';
import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime? picked;

Future<FakeApi> open(WidgetTester t, FakeApi api, String tab, {DateTime Function()? now}) async {
  t.view.physicalSize = const Size(1400, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AdminApp(api: api, openUrl: (_) async {}, now: now, pickDate: (_, _) async => picked));
  await t.pumpAndSettle();
  await t.tap(find.text(tab));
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

bool enabled(WidgetTester t, String key) => t.widget<ButtonStyleButton>(find.byKey(Key(key))).onPressed != null;

DeskAccount account({
  String id = 'acct-1',
  AccountStatus status = AccountStatus.active,
  int uninvoicedCount = 3,
  List<Invoice> invoices = const [],
}) => DeskAccount(
  id: id,
  name: 'Northwind Capital',
  status: status,
  billingEmail: 'ap@northwind.test',
  termsDays: 30,
  members: 2,
  uninvoiced: uninvoicedCount == 0 ? 0 : 42375,
  uninvoicedCount: uninvoicedCount,
  invoices: invoices,
  taxNumber: '123456789RT0001',
  applicantName: 'Morgan Reid',
  applicantEmail: 'morgan@northwind.test',
);

void main() {
  setUp(() => picked = null);

  group('journeys', () {
    testWidgets('a request shows who asked and what for', (t) async {
      final api = desk()..journeys.add(fakeJourney(status: JourneyStatus.requested, quotes: [], account: 'Northwind'));
      await open(t, api, 'Journeys');
      expect(api.calls, contains('adminJourneys true'));
      expect(find.text('Avery Lane · billed to Northwind'), findsOneWidget);
      expect(find.textContaining('8 passengers · 2 bags · 2 cars · class: desk to suggest'), findsOneWidget);
      expect(find.text('Two black SUVs for the bridal party.'), findsOneWidget);
      expect(find.byKey(const Key('complete-j1')), findsNothing);
      await t.tap(find.byKey(const Key('journeys-all')));
      await t.pumpAndSettle();
      expect(api.calls, contains('adminJourneys false'));
    });

    testWidgets('a quote: checked before it is sent, total with HST shown, sent as typed in cents', (t) async {
      final api = desk()..journeys.add(fakeJourney(status: JourneyStatus.requested, quotes: []));
      await open(t, api, 'Journeys');
      await tapKey(t, 'quote-j1');
      await type(t, 'q-label-0', 'Two Black SUVs, 6 hours');
      await type(t, 'q-amount-0', '1,700');
      await t.pumpAndSettle();
      await tapKey(t, 'q-send');
      expect(find.text('Choose the car class.'), findsOneWidget);
      await t.tap(find.byKey(const Key('q-category')));
      await t.pumpAndSettle();
      await t.tap(find.text('Black SUV').last);
      await t.pumpAndSettle();
      await tapKey(t, 'q-add-line');
      await type(t, 'q-label-1', 'Champagne');
      await type(t, 'q-amount-1', '80.555');
      await t.pumpAndSettle();
      await tapKey(t, 'q-send');
      expect(find.text('Each line needs a description and an amount.'), findsOneWidget);
      await type(t, 'q-amount-1', '80');
      await type(t, 'q-fee', '2100');
      await t.pumpAndSettle();
      expect(find.text('Subtotal CA\$1,780.00 · HST 13% CA\$231.40 · Total CA\$2,011.40'), findsOneWidget);
      await tapKey(t, 'q-send');
      expect(find.text('The cancellation fee must be between \$0 and the quote\'s total.'), findsOneWidget);
      await type(t, 'q-fee', '500');
      await type(t, 'q-note', 'Includes gratuity.');
      await tapKey(t, 'q-send');
      expect(api.calls.where((c) => c.startsWith('adminQuoteJourney')), [
        'adminQuoteJourney j1 black_suv Two Black SUVs, 6 hours=170000,Champagne=8000 7d fee=50000 free=72h Includes gratuity.',
      ]);
      expect(find.byKey(const Key('q-send')), findsNothing, reason: 'closed once sent');
    });

    testWidgets('a line can be removed, the last one cannot', (t) async {
      final api = desk()..journeys.add(fakeJourney(status: JourneyStatus.requested, quotes: []));
      await open(t, api, 'Journeys');
      await tapKey(t, 'quote-j1');
      expect(t.widget<IconButton>(find.byKey(const Key('q-remove-0'))).onPressed, isNull);
      await tapKey(t, 'q-add-line');
      await type(t, 'q-label-1', 'Champagne');
      await tapKey(t, 'q-remove-0');
      expect(find.byKey(const Key('q-label-1')), findsNothing);
      expect(t.widget<TextField>(find.byKey(const Key('q-label-0'))).controller!.text, 'Champagne');
    });

    testWidgets('a server refusal is shown on the form', (t) async {
      final api = desk()..journeys.add(fakeJourney(status: JourneyStatus.requested, quotes: []));
      await open(t, api, 'Journeys');
      await tapKey(t, 'quote-j1');
      await t.tap(find.byKey(const Key('q-category')));
      await t.pumpAndSettle();
      await t.tap(find.text('Black SUV').last);
      await t.pumpAndSettle();
      await type(t, 'q-label-0', 'SUV');
      await type(t, 'q-amount-0', '100');
      api.nextError = const ApiException('This request is no longer waiting for a quote.');
      await tapKey(t, 'q-send');
      expect(find.byKey(const Key('q-problem')), findsOneWidget);
      expect(find.text('This request is no longer waiting for a quote.'), findsOneWidget);
    });

    testWidgets('an open quote can be withdrawn; three live quotes stop a fourth', (t) async {
      final api = desk()..journeys.add(fakeJourney());
      await open(t, api, 'Journeys');
      expect(find.text('Black SUV · Sent, waiting for the customer'), findsOneWidget);
      expect(enabled(t, 'quote-j1'), isTrue);
      await tapKey(t, 'withdraw-q1');
      expect(api.calls, contains('adminWithdrawQuote q1'));

      api.journeys
        ..clear()
        ..add(
          fakeJourney(
            quotes: [
              fakeJourneyQuote(id: 'q1'),
              fakeJourneyQuote(id: 'q2'),
              fakeJourneyQuote(id: 'q3'),
              fakeJourneyQuote(id: 'q4', status: 'expired'),
            ],
          ),
        );
      await t.tap(find.byKey(const Key('journeys-all')));
      await t.pumpAndSettle();
      expect(enabled(t, 'quote-j1'), isFalse);
      expect(find.text('Withdraw a quote before sending a fourth.'), findsOneWidget);
      expect(find.byKey(const Key('withdraw-q4')), findsNothing, reason: 'an expired quote is not live');
    });

    testWidgets('two live quotes and an expired one still allow another', (t) async {
      final api = desk()
        ..journeys.add(
          fakeJourney(
            quotes: [
              fakeJourneyQuote(id: 'q1'),
              fakeJourneyQuote(id: 'q2'),
              fakeJourneyQuote(id: 'q3', status: 'expired'),
            ],
          ),
        );
      await open(t, api, 'Journeys');
      expect(enabled(t, 'quote-j1'), isTrue);
    });

    testWidgets('closing asks why; the customer sees it', (t) async {
      final api = desk()..journeys.add(fakeJourney());
      await open(t, api, 'Journeys');
      await tapKey(t, 'close-j1');
      await answer(t, 'Every car is taken that weekend.');
      expect(api.calls, contains('adminCloseJourney j1 Every car is taken that weekend.'));
    });

    testWidgets('a booked journey can be completed only once it has started', (t) async {
      final booked = fakeJourney(
        status: JourneyStatus.booked,
        quotes: [fakeJourneyQuote(status: 'accepted')],
        acceptedQuoteId: 'q1',
      );
      var api = desk()..journeys.add(booked);
      await open(t, api, 'Journeys');
      expect(find.byKey(const Key('quote-j1')), findsNothing);
      expect(find.byKey(const Key('close-j1')), findsNothing);
      expect(enabled(t, 'complete-j1'), isFalse);
      expect(find.text('Can be completed once it has started.'), findsOneWidget);

      api = desk()..journeys.add(booked);
      await open(t, api, 'Journeys', now: () => booked.startsAt);
      await tapKey(t, 'complete-j1');
      expect(api.calls, contains('adminCompleteJourney j1'));
    });
  });

  group('business accounts', () {
    testWidgets('an application: approve with payment terms, which are checked first', (t) async {
      final api = desk()..deskAccounts.add(account(status: AccountStatus.pending, uninvoicedCount: 0));
      await open(t, api, 'Business');
      expect(find.text('WAITING FOR APPROVAL'), findsOneWidget);
      expect(find.text('Applied by Morgan Reid · morgan@northwind.test'), findsOneWidget);
      expect(find.byKey(const Key('issue-acct-1')), findsNothing, reason: 'nothing to invoice before approval');
      await tapKey(t, 'approve-account-acct-1');
      await type(t, 'terms-days', '120');
      await t.tap(find.byKey(const Key('confirm-approve')));
      await t.pumpAndSettle();
      expect(find.text('Payment terms: 0 to 90 days.'), findsOneWidget);
      expect(api.calls.where((c) => c.startsWith('adminSetBusinessStatus')), isEmpty);
      await type(t, 'terms-days', '45');
      await t.tap(find.byKey(const Key('confirm-approve')));
      await t.pumpAndSettle();
      expect(api.calls, contains('adminSetBusinessStatus acct-1 active 45d'));
      expect(find.text('Approved.'), findsOneWidget);
    });

    testWidgets('an application can be rejected with a reason', (t) async {
      final api = desk()..deskAccounts.add(account(status: AccountStatus.pending, uninvoicedCount: 0));
      await open(t, api, 'Business');
      await tapKey(t, 'reject-account-acct-1');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('adminSetBusinessStatus')), isEmpty, reason: 'cancelled');
      await tapKey(t, 'reject-account-acct-1');
      await answer(t, 'We could not confirm the company.');
      expect(api.calls, contains('adminSetBusinessStatus acct-1 rejected We could not confirm the company.'));
    });

    testWidgets('suspending needs a reason; reactivating does not change the terms', (t) async {
      final api = desk()
        ..deskAccounts.addAll([account(), account(id: 'acct-2', status: AccountStatus.suspended, uninvoicedCount: 0)]);
      await open(t, api, 'Business');
      await tapKey(t, 'suspend-acct-1');
      await answer(t, '');
      expect(find.text('Say why, so they know.'), findsOneWidget);
      expect(find.byKey(const Key('issue-acct-2')), findsOneWidget, reason: 'a suspended account still owes');
      await tapKey(t, 'reactivate-acct-2');
      expect(api.calls, contains('adminSetBusinessStatus acct-2 active'));
      expect(find.text('Reactivated.'), findsOneWidget);
      expect(find.byKey(const Key('suspend-acct-2')), findsNothing);
    });

    testWidgets('issuing an invoice up to a chosen date says its number', (t) async {
      final api = desk()..deskAccounts.add(account());
      await open(t, api, 'Business');
      expect(find.text('Not invoiced yet: 3 items, CA\$423.75'), findsOneWidget);
      await tapKey(t, 'issue-acct-1');
      expect(api.calls.where((c) => c.startsWith('adminIssueInvoice')), isEmpty, reason: 'no date chosen');
      picked = DateTime(2026, 11, 30);
      await tapKey(t, 'issue-acct-1');
      expect(api.calls, contains('adminIssueInvoice acct-1 2026-11-30'));
      expect(find.text('Invoice CNC-2026-0001 issued.'), findsOneWidget);
    });

    testWidgets('with nothing to invoice the button is off; a refusal is shown', (t) async {
      final api = desk()..deskAccounts.addAll([account(uninvoicedCount: 0), account(id: 'acct-2')]);
      await open(t, api, 'Business');
      expect(find.text('Nothing waiting to be invoiced.'), findsOneWidget);
      expect(enabled(t, 'issue-acct-1'), isFalse);
      picked = DateTime(2026, 11, 30);
      api.nextError = const ApiException('Nothing to invoice up to that date.');
      await tapKey(t, 'issue-acct-2');
      expect(find.byKey(const Key('action-error')), findsOneWidget);
      expect(find.text('Nothing to invoice up to that date.'), findsOneWidget);
    });

    testWidgets('a due invoice is marked paid with its reference, or voided with a reason', (t) async {
      final api = desk()..deskAccounts.add(account(invoices: [fakeInvoice()]));
      await open(t, api, 'Business');
      await tapKey(t, 'invoice-inv-1');
      expect(find.textContaining('cancellation fee'), findsOneWidget);
      await tapKey(t, 'paid-inv-1');
      expect(find.text('Paid: CNC-2026-0001 · CA\$138.00'), findsOneWidget);
      await answer(t, 'EFT 2044');
      expect(api.calls, contains('adminMarkInvoicePaid inv-1 EFT 2044'));
      await tapKey(t, 'void-inv-1');
      await answer(t, 'Wrong period');
      expect(api.calls, contains('adminVoidInvoice inv-1 Wrong period'));
    });

    testWidgets('a paid or void invoice has nothing left to do', (t) async {
      final api = desk()
        ..deskAccounts.add(
          account(
            invoices: [
              fakeInvoice(status: 'paid'),
              fakeInvoice(id: 'inv-2', status: 'void'),
            ],
          ),
        );
      await open(t, api, 'Business');
      await tapKey(t, 'invoice-inv-1');
      await tapKey(t, 'invoice-inv-2');
      expect(find.textContaining('cancellation fee'), findsNWidgets(2), reason: 'both are open');
      for (final k in ['paid-inv-1', 'void-inv-1', 'paid-inv-2', 'void-inv-2']) {
        expect(find.byKey(Key(k)), findsNothing, reason: k);
      }
      expect(find.textContaining('Paid · EFT 1001'), findsOneWidget);
      expect(find.textContaining('Void · Wrong period'), findsOneWidget);
    });
  });
}
