import 'package:intl/intl.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Every time CONCIERGE shows is Toronto time; the database stores instants (`timestamptz`).
class TorontoTime {
  TorontoTime._();
  static tz.Location? _loc;
  static tz.Location get location {
    if (_loc == null) {
      tzdata.initializeTimeZones();
      _loc = tz.getLocation('America/Toronto');
    }
    return _loc!;
  }

  static tz.TZDateTime of(DateTime instant) => tz.TZDateTime.from(instant, location);

  /// "Sat, Dec 5 · 7:00 PM ET"
  static String format(DateTime instant) {
    final t = of(instant);
    return '${DateFormat('EEE, MMM d').format(t)} · ${DateFormat('h:mm a').format(t)} ET';
  }

  /// The instant for a date and wall-clock time in Toronto, or `null` when that time does not exist there
  /// (the hour skipped when the clocks go forward). An hour that happens twice reads as the first one.
  static DateTime? toInstant(DateTime date, int hour, int minute) {
    final t = tz.TZDateTime(location, date.year, date.month, date.day, hour, minute);
    if (t.hour != hour || t.minute != minute || t.day != date.day) return null;
    return t.toUtc();
  }

  /// Today's date in Toronto (the date part only).
  static DateTime today([DateTime? now]) {
    final t = of(now ?? DateTime.now());
    return DateTime(t.year, t.month, t.day);
  }
}
