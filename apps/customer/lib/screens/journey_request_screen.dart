import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'place_picker.dart';

/// Asks for a date and time in Toronto; null when cancelled or when that time does not exist there.
typedef WhenPicker = Future<DateTime?> Function(BuildContext context, String help, DateTime now);

Future<DateTime?> pickTorontoWhen(BuildContext context, String help, DateTime now) async {
  final today = TorontoTime.today(now);
  final date = await showDatePicker(
    context: context,
    firstDate: today,
    lastDate: today.add(const Duration(days: 365)),
    initialDate: today.add(const Duration(days: 2)),
    helpText: '$help (Toronto)',
  );
  if (date == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: const TimeOfDay(hour: 15, minute: 0),
    helpText: help,
  );
  if (time == null) return null;
  return TorontoTime.toInstant(date, time.hour, time.minute);
}

/// Ask the desk for a quote: weddings, airport meet and greet, groups, tours. Nothing is booked or charged until a
/// quote is accepted.
class JourneyRequestScreen extends StatefulWidget {
  const JourneyRequestScreen({super.key, this.accounts = const [], this.now, this.pickWhen = pickTorontoWhen});
  final List<BusinessAccountSummary> accounts;
  final DateTime Function()? now;
  final WhenPicker pickWhen;
  @override
  State<JourneyRequestScreen> createState() => _JourneyRequestScreenState();
}

class _JourneyRequestScreenState extends State<JourneyRequestScreen> {
  final _draft = JourneyDraft();
  final _notes = TextEditingController();

  /// Kept across retries of the same request (a lost answer never makes two); replaced when anything changes.
  String _key = const Uuid().v4();
  String? _error;
  bool _busy = false;

  DateTime _now() => (widget.now ?? DateTime.now)();

  void _change(void Function() f) => setState(() {
    f();
    _error = null;
    _key = const Uuid().v4();
  });

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _when({required bool end}) async {
    final at = await widget.pickWhen(context, end ? 'Ends' : 'Starts', _now());
    if (!mounted) return;
    if (at == null) return;
    _change(() => end ? _draft.endsAt = at : _draft.startsAt = at);
  }

  Future<void> _send() async {
    if (_busy) return;
    _draft.notes = _notes.text;
    final problem = journeyProblem(_draft, now: _now());
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ApiScope.of(context).requestJourney(_draft, _key);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _stepper(String label, int value, int min, int max, void Function(int) set) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(
        key: Key('$label-minus'),
        onPressed: value > min ? () => _change(() => set(value - 1)) : null,
        icon: const Icon(Icons.remove_circle_outline),
      ),
      SizedBox(
        width: 28,
        child: Text('$value', key: Key('$label-value'), textAlign: TextAlign.center),
      ),
      IconButton(
        key: Key('$label-plus'),
        onPressed: value < max ? () => _change(() => set(value + 1)) : null,
        icon: const Icon(Icons.add_circle_outline),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final d = _draft;
    final usable = [
      for (final a in widget.accounts)
        if (a.usable) a,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('A bespoke journey')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          const Text(
            'Tell us what you need. The desk sends you a quote here; nothing is booked until you accept it.',
            style: TextStyle(color: Palette.muted),
          ),
          const SizedBox(height: 16),
          const Eyebrow('Occasion'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final o in Occasion.values)
                ChoiceChip(
                  key: Key('occasion-${o.db}'),
                  label: Text(o.label),
                  selected: d.occasion == o,
                  onSelected: (_) => _change(() => d.occasion = o),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Card(
            child: ListTile(
              key: const Key('j-pickup'),
              leading: const Icon(Icons.trip_origin),
              title: Text(d.pickup?.label ?? 'Where it starts'),
              subtitle: d.pickup == null ? null : Text(d.pickup!.address),
              onTap: () async {
                final p = await pickPlace(context, 'Where it starts');
                if (p != null) _change(() => d.pickup = p);
              },
            ),
          ),
          Card(
            child: ListTile(
              key: const Key('j-dropoff'),
              leading: const Icon(Icons.place_outlined),
              title: Text(d.dropoff?.label ?? 'Destination (optional)'),
              subtitle: d.dropoff == null ? null : Text(d.dropoff!.address),
              trailing: d.dropoff == null
                  ? null
                  : IconButton(
                      tooltip: 'Remove',
                      onPressed: () => _change(() => d.dropoff = null),
                      icon: const Icon(Icons.close),
                    ),
              onTap: () async {
                final p = await pickPlace(context, 'Destination');
                if (p != null) _change(() => d.dropoff = p);
              },
            ),
          ),
          Card(
            child: ListTile(
              key: const Key('j-starts'),
              leading: const Icon(Icons.schedule),
              title: Text(d.startsAt == null ? 'When it starts' : TorontoTime.format(d.startsAt!)),
              subtitle: const Text('Toronto time · at least 24 hours ahead'),
              onTap: () => _when(end: false),
            ),
          ),
          Card(
            child: ListTile(
              key: const Key('j-ends'),
              leading: const Icon(Icons.schedule_outlined),
              title: Text(d.endsAt == null ? 'When it ends (optional)' : TorontoTime.format(d.endsAt!)),
              onTap: () => _when(end: true),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<Category?>(
            key: const Key('j-category'),
            isExpanded: true,
            initialValue: d.category,
            decoration: const InputDecoration(labelText: 'Car class'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Let the desk suggest')),
              for (final c in Category.values) DropdownMenuItem(value: c, child: Text(c.label)),
            ],
            onChanged: (c) => _change(() => d.category = c),
          ),
          const SizedBox(height: 8),
          _stepper('Passengers', d.passengers, 1, 60, (v) => d.passengers = v),
          _stepper('Bags', d.bags, 0, 60, (v) => d.bags = v),
          _stepper('Cars', d.vehicles, 1, 20, (v) => d.vehicles = v),
          const SizedBox(height: 8),
          TextField(
            key: const Key('j-notes'),
            controller: _notes,
            maxLines: 4,
            maxLength: 1000,
            onChanged: (_) => setState(() => _key = const Uuid().v4()),
            decoration: const InputDecoration(
              labelText: 'About the journey',
              hintText: 'Stops, timings, flight number, signs, decorations, anything the chauffeurs should know',
            ),
          ),
          if (usable.isNotEmpty)
            DropdownButtonFormField<String?>(
              key: const Key('j-bill-to'),
              isExpanded: true,
              initialValue: d.businessAccountId,
              decoration: const InputDecoration(labelText: 'Bill to'),
              items: [
                const DropdownMenuItem(value: null, child: Text('Me')),
                for (final a in usable) DropdownMenuItem(value: a.id, child: Text(a.name)),
              ],
              onChanged: (v) => _change(() => d.businessAccountId = v),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                key: const Key('j-error'),
                style: const TextStyle(color: Palette.danger),
              ),
            ),
          const SizedBox(height: 20),
          FilledButton(
            key: const Key('j-send'),
            onPressed: _busy ? null : _send,
            child: Text(_busy ? 'Sending…' : 'Ask for a quote'),
          ),
        ],
      ),
    );
  }
}
