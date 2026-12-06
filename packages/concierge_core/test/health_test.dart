import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

void main() {
  test('reads the checks and drops what it cannot trust', () {
    final rows = HealthCheck.listFrom([
      {'key': 'offers_stuck', 'kind': 'job', 'label': 'Ride offers', 'count': 2},
      {'key': 'chats_waiting', 'kind': 'waiting', 'label': 'Conversations', 'count': 0},
      {'key': 'invoices_overdue', 'kind': 'soon', 'label': 'Invoices', 'count': 3.0},
      {'key': 'x', 'kind': 'other', 'label': 'Unknown kind', 'count': 1},
      {'key': '', 'kind': 'job', 'label': 'No key', 'count': 1},
      {'key': 'y', 'kind': 'job', 'label': '', 'count': 1},
      {'key': 'z', 'kind': 'job', 'label': 'Half', 'count': 1.5},
      {'key': 'w', 'kind': 'job', 'label': 'Negative', 'count': -1},
      {'key': 'v', 'kind': 'job', 'label': 'Text', 'count': '4'},
      {'kind': 'job', 'label': 'Missing key', 'count': 1},
      'not a row',
    ]);
    expect([for (final r in rows) '${r.key}:${r.kind.name}:${r.count}'],
        ['offers_stuck:job:2', 'chats_waiting:waiting:0', 'invoices_overdue:soon:3']);
    expect(rows.first.label, 'Ride offers');
    expect(HealthCheck.listFrom(null), isEmpty);
    expect(HealthCheck.listFrom({'key': 'a'}), isEmpty);
  });

  test('only a job with work left undone is a problem', () {
    expect(const HealthCheck('a', HealthKind.job, 'A', 1).isProblem, isTrue);
    expect(const HealthCheck('a', HealthKind.job, 'A', 0).isProblem, isFalse);
    expect(const HealthCheck('a', HealthKind.waiting, 'A', 5).isProblem, isFalse);
    expect(const HealthCheck('a', HealthKind.soon, 'A', 5).isProblem, isFalse);
  });

  test('headings', () {
    expect([for (final k in HealthKind.values) k.heading], ['Scheduled jobs', 'Waiting for the desk', 'Coming due']);
    expect(HealthKind.fromDb('job'), HealthKind.job);
    expect(HealthKind.fromDb('waiting'), HealthKind.waiting);
    expect(HealthKind.fromDb('soon'), HealthKind.soon);
    expect(HealthKind.fromDb(null), isNull);
  });
}
