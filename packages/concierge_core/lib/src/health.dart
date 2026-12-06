// What the desk watches (the database's `admin_health`): whether the scheduled jobs are running, and what is
// waiting for a person. A row it cannot trust is dropped; an unknown kind is never guessed.

enum HealthKind {
  /// A scheduled job seems stopped: anything above zero is wrong.
  job,

  /// People are waiting for the desk.
  waiting,

  /// Something to act on before it is due.
  soon;

  static HealthKind? fromDb(Object? v) => switch (v) { 'job' => job, 'waiting' => waiting, 'soon' => soon, _ => null };

  String get heading => switch (this) {
        job => 'Scheduled jobs',
        waiting => 'Waiting for the desk',
        soon => 'Coming due',
      };
}

class HealthCheck {
  const HealthCheck(this.key, this.kind, this.label, this.count);
  final String key, label;
  final HealthKind kind;
  final int count;

  /// A job with work left undone is a problem; anything else above zero is work to do.
  bool get isProblem => kind == HealthKind.job && count > 0;

  static HealthCheck? fromJson(Object? j) {
    if (j is! Map) return null;
    final key = j['key'], label = j['label'], kind = HealthKind.fromDb(j['kind']), count = j['count'];
    if (key is! String || key.isEmpty || label is! String || label.isEmpty || kind == null) return null;
    if (count is! num || count < 0 || count != count.roundToDouble()) return null;
    return HealthCheck(key, kind, label, count.toInt());
  }

  static List<HealthCheck> listFrom(Object? rows) =>
      [for (final x in (rows is List ? rows : const [])) ?fromJson(x)];
}
