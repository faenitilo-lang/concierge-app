import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'place_picker.dart';

/// Chooses a place (tests pass their own).
typedef PlacePick = Future<Place?> Function(BuildContext context, String title);

/// Account > Saved places: up to 10 named places (Home, Work, a hotel) offered first when booking, the places gone to
/// recently with Save, and Remove. Saving under a name already used moves that place.
class SavedPlacesScreen extends StatefulWidget {
  const SavedPlacesScreen({super.key, this.pick = pickPlace});
  final PlacePick pick;
  @override
  State<SavedPlacesScreen> createState() => _SavedPlacesScreenState();
}

class _SavedPlacesScreenState extends State<SavedPlacesScreen> {
  MyPlaces? _mine;
  Object? _error;
  String? _notice;
  bool _busy = false, _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final m = await ApiScope.of(context).myPlaces();
      if (mounted) {
        setState(() {
          _mine = m;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<String?> _askName(Place p) async {
    final name = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text('Name ${p.label}'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, children: [
              for (final n in ['Home', 'Work'])
                ActionChip(key: Key('name-${n.toLowerCase()}'), label: Text(n), onPressed: () => set(() => name.text = n)),
            ]),
            TextField(key: const Key('place-name'), controller: name, maxLength: placeNameMax,
                decoration: const InputDecoration(labelText: 'Name, for example Home or Hotel')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Back')),
            FilledButton(key: const Key('confirm-place-name'), onPressed: () => Navigator.pop(c, name.text),
                child: const Text('Save')),
          ],
        ),
      ),
    );
  }

  Future<void> _save(Place p) async {
    if (_busy) return;
    final name = await _askName(p);
    if (name == null || !mounted) return;
    final problem = placeNameProblem(name);
    if (problem != null) return setState(() => _notice = problem);
    final moved = _mine?.named(name);
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final already = await ApiScope.of(context).savePlace(name.trim(), p);
      _notice = already
          ? '${name.trim()} is already this place.'
          : moved != null
              ? '${moved.name} now points to ${p.label}.'
              : 'Saved. ${name.trim()} is offered first when you book.';
      await _load();
    } on ApiException catch (e) {
      _notice = e.message;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _add() async {
    if (_busy) return;
    final p = await widget.pick(context, 'Place to save');
    if (p == null || !mounted) return;
    await _save(p);
  }

  Future<void> _remove(SavedPlace s) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await ApiScope.of(context).removePlace(s.id);
      _notice = 'Removed ${s.name}.';
      await _load();
    } on ApiException catch (e) {
      _notice = e.message;
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final m = _mine;
    return Scaffold(
      appBar: AppBar(title: const Text('Saved places')),
      body: m == null
          ? (_error != null ? ErrorPanel(_error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(20), children: [
                if (_notice != null)
                  Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_notice!, key: const Key('places-notice'))),
                if (m.saved.isEmpty)
                  const Text('Nothing saved yet. Save Home, Work or a hotel to pick it first when you book.',
                      key: Key('no-saved-places')),
                for (final s in m.saved)
                  ListTile(
                    key: Key('saved-${s.id}'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.bookmark_outline),
                    title: Text(s.name),
                    subtitle: Text('${s.place.label} · ${s.place.address}'),
                    trailing: IconButton(
                      key: Key('remove-place-${s.id}'),
                      tooltip: 'Remove ${s.name}',
                      onPressed: _busy ? null : () => _remove(s),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ),
                const SizedBox(height: 12),
                if (m.full)
                  const Text('You have saved 10 places. Remove one to add another.', key: Key('places-full'),
                      style: TextStyle(color: Palette.muted))
                else
                  OutlinedButton.icon(
                    key: const Key('add-place'),
                    onPressed: _busy ? null : _add,
                    icon: const Icon(Icons.add),
                    label: const Text('Save a place'),
                  ),
                if (m.recent.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  const Eyebrow('Recent'),
                  for (final (i, p) in m.recent.indexed)
                    ListTile(
                      key: Key('recent-$i'),
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history),
                      title: Text(p.label),
                      subtitle: Text(p.address),
                      trailing: m.full
                          ? null
                          : TextButton(key: Key('save-recent-$i'), onPressed: _busy ? null : () => _save(p),
                              child: const Text('Save')),
                    ),
                ],
                const SizedBox(height: 16),
                const Text(
                  'Only you see your saved places. Closing your account removes them.',
                  style: TextStyle(color: Palette.muted, fontSize: 13),
                ),
              ]),
            ),
    );
  }
}
