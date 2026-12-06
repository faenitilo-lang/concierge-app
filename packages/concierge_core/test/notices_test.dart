import 'package:concierge_core/concierge_core.dart';
import 'package:test/test.dart';

Map<String, Object?> row([Map<String, Object?> more = const {}]) => {
      'id': 7, 'kind': 'ride', 'title': 'Sam is confirmed', 'body': 'Yorkville Avenue → Union Station',
      'ride_id': 'r1', 'lost_id': null, 'at': '2026-12-06T20:00:00Z', 'read': false, ...more,
    };

void main() {
  test('a notice as the database sends it', () {
    final n = Notice.fromJson(row())!;
    expect((n.id, n.kind, n.title, n.body, n.rideId, n.lostId, n.at, n.read),
        (7, NoticeKind.ride, 'Sam is confirmed', 'Yorkville Avenue → Union Station', 'r1', null,
            DateTime.utc(2026, 12, 6, 20), false));
    final l = Notice.fromJson(row({'kind': 'lost', 'lost_id': 'l1', 'read': true, 'body': null}))!;
    expect((l.kind, l.lostId, l.read, l.body), (NoticeKind.lost, 'l1', true, ''));
    expect(Notice.fromJson(row({'ride_id': ''}))!.rideId, isNull);
    expect(Notice.fromJson(row({'read': 'true'}))!.read, isFalse);
  });

  test('rows that cannot be trusted are left out', () {
    for (final bad in [
      {'id': '7'}, {'id': null}, {'kind': 'other'}, {'kind': null}, {'title': ''}, {'title': 3}, {'at': 'yesterday'},
      {'at': null},
    ]) {
      expect(Notice.fromJson(row(bad)), isNull, reason: '$bad');
    }
    expect(Notice.fromJson('x'), isNull);
    final m = MyNotices.fromJson({'unread': 2, 'notices': [row(), row({'id': 'x'}), 5, row({'id': 9})]});
    expect([for (final n in m.notices) n.id], [7, 9]);
    expect(m.unread, 2);
  });

  test('the unread count and the newest shown', () {
    expect(MyNotices.fromJson({'unread': -1}).unread, 0);
    expect(MyNotices.fromJson({'unread': '3'}).unread, 0);
    expect(MyNotices.fromJson(null).notices, isEmpty);
    expect(MyNotices.fromJson({'notices': 'x'}).newestId, isNull);
    expect(MyNotices.fromJson({'notices': [row({'id': 4}), row({'id': 12}), row({'id': 9})]}).newestId, 12);
    expect(NoticeKind.fromDb('lost'), NoticeKind.lost);
  });
}
