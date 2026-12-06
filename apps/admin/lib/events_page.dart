import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';

/// Events: the BottlesUp events customers can link a ride to. The desk enters them by hand; nothing is read from
/// BottlesUp's own systems. Changing an event's time or place, or taking it down, flags every ride still to come
/// that is linked to it, so its customer reviews the ride (the ride itself never changes).
class EventsPage extends StatefulWidget {
  const EventsPage({super.key});
  @override
  State<EventsPage> createState() => _EventsPageState();
}

class _EventsPageState extends State<EventsPage> {
  int _round = 0;

  Future<void> _edit(BottlesUpEvent? e) async {
    final flagged = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) => EventForm(event: e)));
    if (flagged == null || !mounted) return;
    setState(() => _round++);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(savedSentence(flagged), key: const Key('event-saved'))));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Events')),
        floatingActionButton: FloatingActionButton.extended(
          key: const Key('add-event'),
          onPressed: () => _edit(null),
          icon: const Icon(Icons.add),
          label: const Text('Add an event'),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 96),
          children: [
            const StandInNote('BottlesUp events are entered here by the desk. Nothing is read from BottlesUp\'s own '
                'systems; check each event with BottlesUp before it is listed.'),
            const SizedBox(height: 12),
            Loader<List<BottlesUpEvent>>(
              key: ValueKey('events-$_round'),
              load: (api) => api.adminEvents(),
              builder: (context, list, reload) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (list.isEmpty) const Text('No events yet.', key: Key('no-events')),
                  for (final e in list)
                    Card(
                      key: Key('event-${e.id}'),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(e.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text('${e.venue} · ${e.place.address}'),
                          Text(e.whenText),
                          if (e.url != null) Text(e.url!, style: const TextStyle(color: Palette.muted)),
                          Text(
                            [
                              if (!e.active) 'Taken down: customers do not see it',
                              linkedSentence(e.linkedRides ?? 0),
                            ].join(' · '),
                            key: Key('event-state-${e.id}'),
                            style: const TextStyle(color: Palette.muted),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton(
                            key: Key('edit-event-${e.id}'),
                            style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
                            onPressed: () => _edit(e),
                            child: const Text('Change'),
                          ),
                        ]),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
}

String linkedSentence(int n) => switch (n) {
      0 => 'No ride linked',
      1 => '1 ride still to come is linked',
      _ => '$n rides still to come are linked',
    };

String savedSentence(int flagged) => switch (flagged) {
      0 => 'Saved.',
      1 => 'Saved. 1 linked ride is flagged for its customer to review.',
      _ => 'Saved. $flagged linked rides are flagged for their customers to review.',
    };

/// Adds or changes an event. Times are typed in Toronto time; the length runs from the start (it may end after
/// midnight). Pops with the number of linked rides flagged for review.
class EventForm extends StatefulWidget {
  const EventForm({super.key, this.event});
  final BottlesUpEvent? event;
  @override
  State<EventForm> createState() => _EventFormState();
}

class _EventFormState extends State<EventForm> {
  late final BottlesUpEvent? _e = widget.event;
  late final _title = TextEditingController(text: _e?.title ?? '');
  late final _venue = TextEditingController(text: _e?.venue ?? '');
  late final _address = TextEditingController(text: _e?.place.address ?? '');
  late final _lat = TextEditingController(text: _e == null ? '' : '${_e.place.lat}');
  late final _lng = TextEditingController(text: _e == null ? '' : '${_e.place.lng}');
  late final _date = TextEditingController(text: _e == null ? '' : _dateText(_e.startsAt));
  late final _time = TextEditingController(text: _e == null ? '' : _timeText(_e.startsAt));
  late final _hours = TextEditingController(text: _e == null ? '5' : _hoursText(_e.endsAt.difference(_e.startsAt)));
  late final _url = TextEditingController(text: _e?.url ?? '');
  late bool _active = _e?.active ?? true;
  bool _busy = false;
  String? _error;

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _dateText(DateTime at) {
    final t = TorontoTime.of(at);
    return '${t.year}-${_two(t.month)}-${_two(t.day)}';
  }

  static String _timeText(DateTime at) {
    final t = TorontoTime.of(at);
    return '${_two(t.hour)}:${_two(t.minute)}';
  }

  static String _hoursText(Duration d) {
    final h = d.inMinutes / 60;
    return h == h.roundToDouble() ? '${h.round()}' : '$h';
  }

  @override
  void dispose() {
    for (final c in [_title, _venue, _address, _lat, _lng, _date, _time, _hours, _url]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fillFrom(Place p) => setState(() {
        if (_venue.text.trim().isEmpty) _venue.text = p.label;
        _address.text = p.address;
        _lat.text = '${p.lat}';
        _lng.text = '${p.lng}';
      });

  Future<void> _sample() async {
    final p = await showDialog<Place>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Sample Toronto places'),
        children: [
          for (final p in samplePlaces)
            SimpleDialogOption(
              key: Key('sample-${p.label}'),
              onPressed: () => Navigator.pop(c, p),
              child: Text('${p.label} · ${p.address}'),
            ),
        ],
      ),
    );
    if (p != null) _fillFrom(p);
  }

  Future<void> _save() async {
    if (_busy) return;
    final when = eventTimes(_date.text, _time.text, _hours.text);
    final lat = double.tryParse(_lat.text.trim()), lng = double.tryParse(_lng.text.trim());
    final address = _address.text.trim();
    final place = lat == null || lng == null || address.isEmpty || lat.abs() > 90 || lng.abs() > 180
        ? null
        : Place(_venue.text.trim().isEmpty ? address : _venue.text.trim(), address, lat, lng);
    final problem = when.problem ??
        eventProblem(title: _title.text, venue: _venue.text, place: place, startsAt: when.starts, endsAt: when.ends,
            url: _url.text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ApiScope.of(context).adminSaveEvent(eventSaveJson(id: _e?.id, title: _title.text,
          venue: _venue.text, place: place!, startsAt: when.starts!, endsAt: when.ends!, url: _url.text,
          active: _active));
      if (mounted) Navigator.of(context).pop(r.flagged);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(String key, TextEditingController c, String label, {String? hint, TextInputType? type}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(key: Key(key), controller: c, keyboardType: type,
            decoration: InputDecoration(labelText: label, hintText: hint)),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(_e == null ? 'Add an event' : 'Change the event')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if ((_e?.linkedRides ?? 0) > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '${linkedSentence(_e!.linkedRides!)}. Changing the time or the address, or taking the event down, '
                  'asks those customers to review their rides; the rides themselves do not change.',
                  key: const Key('linked-warning'),
                  style: const TextStyle(color: Palette.gold),
                ),
              ),
            _field('event-title-field', _title, 'Title'),
            _field('event-venue', _venue, 'Venue'),
            _field('event-address', _address, 'Address'),
            Row(children: [
              Expanded(child: _field('event-lat', _lat, 'Latitude', type: TextInputType.number)),
              const SizedBox(width: 12),
              Expanded(child: _field('event-lng', _lng, 'Longitude', type: TextInputType.number)),
            ]),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(key: const Key('event-sample'), onPressed: _sample,
                  child: const Text('Fill from a sample Toronto place')),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: _field('event-date', _date, 'Date (Toronto)', hint: '2026-12-31')),
              const SizedBox(width: 12),
              Expanded(child: _field('event-time', _time, 'Starts at', hint: '22:00')),
              const SizedBox(width: 12),
              Expanded(child: _field('event-hours', _hours, 'Hours', type: TextInputType.number)),
            ]),
            _field('event-url', _url, 'Link (optional)', hint: 'https://'),
            SwitchListTile(
              key: const Key('event-active'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Listed for customers'),
              subtitle: const Text('Off: taken down. Customers no longer see it, and linked rides are flagged.'),
              value: _active,
              onChanged: (v) => setState(() => _active = v),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, key: const Key('event-error'), style: const TextStyle(color: Palette.danger)),
              ),
            const SizedBox(height: 16),
            FilledButton(key: const Key('save-event'), onPressed: _busy ? null : _save,
                child: Text(_busy ? 'Saving…' : 'Save')),
          ],
        ),
      );
}

/// The start and end of an event typed as a Toronto date, a 24-hour time and a length in hours (more than 0, up to
/// 72). [problem] is set when they cannot be read.
({DateTime? starts, DateTime? ends, String? problem}) eventTimes(String date, String time, String hours) {
  const bad = 'Type the date as 2026-12-31, the time as 22:00 and the length in hours.';
  final d = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(date.trim());
  final t = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(time.trim());
  final h = double.tryParse(hours.trim());
  if (d == null || t == null || h == null) return (starts: null, ends: null, problem: bad);
  final y = int.parse(d[1]!), mo = int.parse(d[2]!), da = int.parse(d[3]!);
  final hh = int.parse(t[1]!), mm = int.parse(t[2]!);
  final day = DateTime(y, mo, da);
  if (day.month != mo || day.day != da || hh > 23 || mm > 59) return (starts: null, ends: null, problem: bad);
  final minutes = (h * 60).round();
  if (minutes < 1 || minutes > 72 * 60) {
    return (starts: null, ends: null, problem: 'The length is in hours, up to 72.');
  }
  final s = TorontoTime.toInstant(day, hh, mm);
  if (s == null) return (starts: null, ends: null, problem: 'That time does not exist in Toronto (the clocks go forward).');
  return (starts: s, ends: s.add(Duration(minutes: minutes)), problem: null);
}
