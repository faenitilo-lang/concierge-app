import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// The hours a chauffeur takes reservations (Toronto time). Edited here, sent all at once with Save.
class HoursTab extends StatefulWidget {
  const HoursTab({super.key, required this.saved, required this.onChanged});
  final List<AvailabilityWindow> saved;
  final Future<void> Function() onChanged;
  @override
  State<HoursTab> createState() => _HoursTabState();
}

/// Every half hour of the day, as minutes from midnight (1440 is midnight at the end of the day).
final halfHours = [for (var m = 0; m <= 1440; m += 30) m];

class _HoursTabState extends State<HoursTab> {
  late List<AvailabilityWindow> _windows = List.of(widget.saved);
  bool _changed = false;
  bool _busy = false;
  String? _notice;

  @override
  void didUpdateWidget(HoursTab old) {
    super.didUpdateWidget(old);
    if (!_changed && old.saved != widget.saved) _windows = List.of(widget.saved);
  }

  Future<void> _add(int weekday) async {
    var start = 18 * 60, end = 24 * 60;
    final w = await showDialog<AvailabilityWindow>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(AvailabilityWindow.days[weekday]),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<int>(
              key: const Key('from'),
              initialValue: start,
              decoration: const InputDecoration(labelText: 'From'),
              items: [for (final m in halfHours.take(48)) DropdownMenuItem(value: m, child: Text(AvailabilityWindow.clock(m)))],
              onChanged: (m) => set(() => start = m ?? start),
            ),
            DropdownButtonFormField<int>(
              key: const Key('to'),
              initialValue: end,
              decoration: const InputDecoration(labelText: 'To'),
              items: [for (final m in halfHours.skip(1)) DropdownMenuItem(value: m, child: Text(AvailabilityWindow.clock(m)))],
              onChanged: (m) => set(() => end = m ?? end),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            FilledButton(key: const Key('add-window'),
                onPressed: () => Navigator.pop(c, AvailabilityWindow(weekday, start, end)), child: const Text('Add')),
          ],
        ),
      ),
    );
    if (w == null) return;
    setState(() {
      _windows = [..._windows, w]..sort((a, b) => a.weekday != b.weekday ? a.weekday - b.weekday : a.start - b.start);
      _changed = true;
      _notice = null;
    });
  }

  Future<void> _save() async {
    if (_busy) return;
    final problem = availabilityProblem(_windows);
    if (problem != null) return setState(() => _notice = problem);
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await ApiScope.of(context).setAvailability(_windows);
      if (!mounted) return;
      setState(() {
        _changed = false;
        _notice = 'Saved.';
      });
      await widget.onChanged();
    } on ApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 32), children: [
        const Text('Reservations are offered to you in these hours, Toronto time. Rides for now come when you are online.',
            style: TextStyle(color: Palette.muted)),
        const SizedBox(height: 12),
        for (var d = 0; d < 7; d++)
          Card(
            key: Key('day-$d'),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 100, child: Padding(padding: const EdgeInsets.only(top: 12),
                    child: Text(AvailabilityWindow.days[d], style: const TextStyle(fontWeight: FontWeight.w600)))),
                Expanded(
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final w in _windows.where((w) => w.weekday == d))
                      InputChip(
                        key: ObjectKey(w),
                        label: Text(w.label),
                        onDeleted: () => setState(() {
                          _windows = [..._windows]..remove(w);
                          _changed = true;
                          _notice = null;
                        }),
                      ),
                    if (!_windows.any((w) => w.weekday == d))
                      const Padding(padding: EdgeInsets.only(top: 12), child: Text('Off', style: TextStyle(color: Palette.muted))),
                  ]),
                ),
                IconButton(key: Key('add-$d'), tooltip: 'Add hours', onPressed: () => _add(d), icon: const Icon(Icons.add)),
              ]),
            ),
          ),
        if (_notice != null)
          Padding(padding: const EdgeInsets.only(top: 12),
              child: Text(_notice!, key: const Key('hours-notice'), style: const TextStyle(color: Palette.gold))),
        const SizedBox(height: 16),
        FilledButton(key: const Key('save-hours'), onPressed: _busy || !_changed ? null : _save,
            child: Text(_busy ? 'Saving…' : 'Save hours')),
      ]);
}
