import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// Choose a place. Until address search is connected, these are sample Toronto places, and the sheet says so.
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
  @override
  Widget build(BuildContext context) {
    final results = searchPlaces(_q);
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
          ]),
        ),
        Expanded(
          child: results.isEmpty
              ? const Center(child: Text('No sample place matches. Try "airport" or "Union".'))
              : ListView.separated(
                  itemCount: results.length,
                  separatorBuilder: (_, _) => const Divider(indent: 20, endIndent: 20),
                  itemBuilder: (_, i) => ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    title: Text(results[i].label),
                    subtitle: Text(results[i].address),
                    onTap: () => Navigator.pop(context, results[i]),
                  ),
                ),
        ),
      ]),
    );
  }
}
