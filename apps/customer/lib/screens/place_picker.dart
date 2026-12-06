import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// Choose a place: the customer's saved places and recent ones first, then the sample Toronto places (until address
/// search is connected; the sheet says so).
Future<Place?> pickPlace(BuildContext context, String title) => showModalBottomSheet<Place>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PlaceSheet(title: title),
    );

class _PlaceSheet extends StatefulWidget {
  const _PlaceSheet({required this.title});
  final String title;
  @override
  State<_PlaceSheet> createState() => _PlaceSheetState();
}

class _PlaceSheetState extends State<_PlaceSheet> {
  String _q = '';
  MyPlaces? _mine;
  bool _mineFailed = false, _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _loadMine();
    }
  }

  Future<void> _loadMine() async {
    try {
      final m = await ApiScope.of(context).myPlaces();
      if (mounted) setState(() => _mine = m);
    } on ApiException {
      if (mounted) setState(() => _mineFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final saved = [for (final s in _mine?.saved ?? const <SavedPlace>[]) if (s.matches(q)) s];
    final recent = [
      for (final p in _mine?.recent ?? const <Place>[])
        if (q.isEmpty || p.label.toLowerCase().contains(q) || p.address.toLowerCase().contains(q)) p,
    ];
    final results = searchPlaces(_q);
    Widget tile(Place p, {Key? key, String? title, IconData? icon}) => ListTile(
          key: key,
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          leading: icon == null ? null : Icon(icon),
          title: Text(title ?? p.label),
          subtitle: Text(title == null ? p.address : '${p.label} · ${p.address}'),
          onTap: () => Navigator.pop(context, p),
        );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            TextField(key: const Key('place-search'), autofocus: true,
                decoration: const InputDecoration(hintText: 'Search places', prefixIcon: Icon(Icons.search)),
                onChanged: (v) => setState(() => _q = v)),
            const SizedBox(height: 10),
            const StandInNote('Sample Toronto places. Full address search arrives when Google Maps is connected.'),
            if (_mineFailed)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Your saved places could not be loaded.', key: Key('places-error'),
                    style: TextStyle(color: Palette.muted, fontSize: 13)),
              ),
          ]),
        ),
        Expanded(
          child: ListView(children: [
            if (saved.isNotEmpty) ...[
              const Padding(padding: EdgeInsets.fromLTRB(20, 8, 20, 0), child: Eyebrow('Saved')),
              for (final s in saved)
                tile(s.place, key: Key('saved-place-${s.id}'), title: s.name, icon: Icons.bookmark_outline),
            ],
            if (recent.isNotEmpty) ...[
              const Padding(padding: EdgeInsets.fromLTRB(20, 8, 20, 0), child: Eyebrow('Recent')),
              for (final (i, p) in recent.indexed) tile(p, key: Key('recent-place-$i'), icon: Icons.history),
            ],
            if (saved.isNotEmpty || recent.isNotEmpty)
              const Padding(padding: EdgeInsets.fromLTRB(20, 8, 20, 0), child: Eyebrow('Places')),
            if (results.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: Text('No sample place matches. Try "airport" or "Union".')),
              )
            else
              for (final (i, p) in results.indexed) ...[
                if (i > 0) const Divider(indent: 20, endIndent: 20),
                tile(p),
              ],
          ]),
        ),
      ]),
    );
  }
}
