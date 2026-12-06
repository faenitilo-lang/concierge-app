import 'dart:io';

import 'package:concierge_admin/app.dart';
import 'package:concierge_admin/health_page.dart';
import 'package:concierge_client/concierge_client.dart';
import 'package:concierge_client/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> row(String key, String kind, int count) =>
    {'key': key, 'kind': kind, 'label': 'Label of $key', 'count': count};

List<Map<String, Object?>> allClear() => [
      row('offers_stuck', 'job', 0),
      row('addons_stuck', 'job', 0),
      row('rides_unserved', 'waiting', 0),
      row('chats_waiting', 'waiting', 0),
      row('invoices_overdue', 'soon', 0),
    ];

Future<FakeApi> openHealth(WidgetTester t, FakeApi api) async {
  t.view.physicalSize = const Size(1400, 1300);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AdminApp(api: api, openUrl: (_) async {}));
  await t.pumpAndSettle();
  await t.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Health')));
  await t.pumpAndSettle();
  return api;
}

FakeApi desk() => FakeApi(userId: 'a', role: 'admin');
String text(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).data!;
Color? colour(WidgetTester t, String key) => (t.widget(find.byKey(Key(key))) as Text).style?.color;

void main() {
  testWidgets('all clear: the jobs are running, the counts are grouped, nothing to open', (t) async {
    final api = desk()..healthRows.addAll(allClear());
    await openHealth(t, api);
    expect(api.calls.where((c) => c == 'adminHealth'), hasLength(1));
    expect(text(t, 'health-summary'), 'The scheduled jobs are running.');
    expect(colour(t, 'health-summary'), isNull);
    expect(find.text('SCHEDULED JOBS'), findsOneWidget);
    expect(find.text('WAITING FOR THE DESK'), findsOneWidget);
    expect(find.text('COMING DUE'), findsOneWidget);
    expect(find.text('Label of offers_stuck'), findsOneWidget);
    expect(text(t, 'health-count-chats_waiting'), '0');
    expect(colour(t, 'health-count-offers_stuck'), Palette.muted);
    expect(find.byType(OutlinedButton), findsNothing);
    // Jobs first, then waiting, then coming due.
    final y = [for (final k in ['SCHEDULED JOBS', 'WAITING FOR THE DESK', 'COMING DUE']) t.getTopLeft(find.text(k)).dy];
    expect(y, orderedEquals([...y]..sort()));
    expect(t.getTopLeft(find.text('Label of addons_stuck')).dy, lessThan(y[1]));
    expect(t.getTopLeft(find.text('Label of invoices_overdue')).dy, greaterThan(y[2]));
  });

  testWidgets('a stopped job is said in red, with where to look', (t) async {
    final api = desk()
      ..healthRows.addAll(allClear())
      ..healthRows[1] = row('addons_stuck', 'job', 3);
    await openHealth(t, api);
    expect(text(t, 'health-summary'), startsWith('A scheduled job seems stopped'));
    expect(text(t, 'health-summary'), contains('Database > Cron'));
    expect(colour(t, 'health-summary'), Palette.danger);
    expect(text(t, 'health-count-addons_stuck'), '3');
    expect(colour(t, 'health-count-addons_stuck'), Palette.danger);
    expect(colour(t, 'health-count-offers_stuck'), Palette.muted);
    expect(find.byKey(const Key('open-addons_stuck')), findsNothing);
  });

  testWidgets('no job check came back: not called running', (t) async {
    final api = desk()..healthRows.add(row('chats_waiting', 'waiting', 0));
    await openHealth(t, api);
    expect(text(t, 'health-summary'), 'The scheduled jobs could not be checked.');
    expect(find.text('SCHEDULED JOBS'), findsNothing);
    expect(find.text('COMING DUE'), findsNothing);
  });

  testWidgets('work waiting is gold and opens its page', (t) async {
    final api = desk()
      ..healthRows.addAll(allClear())
      ..healthRows[3] = row('chats_waiting', 'waiting', 2);
    await openHealth(t, api);
    expect(text(t, 'health-summary'), 'The scheduled jobs are running.');
    expect(colour(t, 'health-count-chats_waiting'), Palette.gold);
    expect(find.byKey(const Key('open-rides_unserved')), findsNothing);
    expect(find.text('Open Chat'), findsOneWidget);
    await t.tap(find.byKey(const Key('open-chats_waiting')));
    await t.pumpAndSettle();
    expect(t.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex, 9);
    expect(api.calls, contains('adminChats true'));
  });

  testWidgets('every page a check opens is the page it names', (t) async {
    final api = desk()..healthRows.addAll([for (final k in healthPage.keys) row(k, 'waiting', 1)]);
    await openHealth(t, api);
    final rail = t.widget<NavigationRail>(find.byType(NavigationRail));
    for (final MapEntry(key: k, value: (i, name)) in healthPage.entries) {
      expect((rail.destinations[i].label as Text).data, name, reason: k);
    }
    for (final MapEntry(key: k, value: (i, name)) in healthPage.entries) {
      await t.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Health')));
      await t.pumpAndSettle();
      final b = find.byKey(Key('open-$k'));
      await t.ensureVisible(b);
      await t.pumpAndSettle();
      expect(find.descendant(of: b, matching: find.text('Open $name')), findsOneWidget);
      await t.tap(b);
      await t.pumpAndSettle();
      expect(t.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex, i, reason: k);
    }
  });

  testWidgets('a failed check says so; Try again and Check again ask again', (t) async {
    final api = desk()..healthRows.addAll(allClear());
    await openHealth(t, api);
    api.nextError = const ApiException('Could not load the checks. Try again.');
    await t.tap(find.byKey(const Key('refresh-health')));
    await t.pumpAndSettle();
    expect(find.text('Could not load the checks. Try again.'), findsOneWidget);
    expect(find.byKey(const Key('health-summary')), findsNothing);
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    expect(text(t, 'health-summary'), 'The scheduled jobs are running.');

    api.healthRows[0] = row('offers_stuck', 'job', 1);
    await t.tap(find.byKey(const Key('refresh-health')));
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c == 'adminHealth'), hasLength(4));
    expect(text(t, 'health-count-offers_stuck'), '1');
    expect(text(t, 'health-summary'), startsWith('A scheduled job seems stopped'));
  });

  test('the summary', () {
    expect(healthSummary(const []), 'The scheduled jobs could not be checked.');
    expect(healthSummary(const [HealthCheck('a', HealthKind.waiting, 'A', 4)]),
        'The scheduled jobs could not be checked.');
    expect(healthSummary(const [HealthCheck('a', HealthKind.job, 'A', 0), HealthCheck('b', HealthKind.soon, 'B', 9)]),
        'The scheduled jobs are running.');
  });

  test('the page links only checks the database has, and knows every kind it sends', () {
    final sql = [
      for (final f in Directory('../../supabase/migrations').listSync().whereType<File>())
        if (f.readAsStringSync().contains('function public.admin_health()')) f.readAsStringSync(),
    ].join('\n');
    final keys = {for (final m in RegExp(r"'key', '(\w+)'").allMatches(sql)) m[1]!};
    final kinds = {for (final m in RegExp(r"'kind', '(\w+)'").allMatches(sql)) m[1]!};
    expect(keys, hasLength(15));
    expect((healthPage['ratings_waiting'], healthPage['journeys_crew']), ((13, 'Ratings'), (4, 'Journeys')));
    expect((healthPage['lost_unanswered'], healthPage['lost_found']), ((14, 'Lost property'), (14, 'Lost property')));
    expect(keys.containsAll(healthPage.keys), isTrue, reason: '${healthPage.keys.toSet().difference(keys)}');
    expect(kinds, {for (final k in HealthKind.values) k.name});
  });
}
