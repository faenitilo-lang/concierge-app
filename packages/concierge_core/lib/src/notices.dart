// Notices (`my_notices`, `read_notices`): what happened to a ride or a lost property report, written by the database
// for the person it concerns. These read its answers; the database decides who is told what.

/// What a notice is about.
enum NoticeKind {
  ride('ride'),
  lost('lost');

  const NoticeKind(this.db);
  final String db;

  static NoticeKind? fromDb(Object? s) => [for (final k in values) if (k.db == s) k].firstOrNull;
}

/// One notice.
class Notice {
  const Notice({required this.id, required this.kind, required this.title, required this.body, required this.at,
      this.rideId, this.lostId, this.read = false});
  final int id;
  final NoticeKind kind;
  final String title, body;
  final DateTime at;
  final String? rideId, lostId;
  final bool read;

  /// Null for a row that cannot be trusted (it is left out).
  static Notice? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], kind = NoticeKind.fromDb(j['kind']), title = j['title'], at = j['at'];
    final when = at is String ? DateTime.tryParse(at) : null;
    if (id is! int || kind == null || title is! String || title.isEmpty || when == null) return null;
    String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
    return Notice(id: id, kind: kind, title: title, body: j['body'] is String ? j['body'] as String : '', at: when,
        rideId: str(j['ride_id']), lostId: str(j['lost_id']), read: j['read'] == true);
  }
}

/// What `my_notices` answers: the last 90 days, newest first (up to 50), and how many are unread.
class MyNotices {
  const MyNotices(this.unread, this.notices);
  final int unread;
  final List<Notice> notices;

  /// The newest notice shown: reading marks up to it, so one arriving meanwhile stays unread.
  int? get newestId => notices.isEmpty ? null : notices.map((n) => n.id).reduce((a, b) => a > b ? a : b);

  static MyNotices fromJson(Object? j) {
    final m = j is Map ? j : const {};
    final u = m['unread'];
    return MyNotices(u is int && u > 0 ? u : 0,
        [for (final x in (m['notices'] is List ? m['notices'] as List : const [])) ?Notice.fromJson(x)]);
  }
}
