import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'choose_chauffeur.dart';

/// Every ride, newest first, with what the desk can do: send one out again, offer it to a chauffeur it chooses, or
/// cancel it.
class RidesPage extends StatefulWidget {
  const RidesPage({super.key});
  @override
  State<RidesPage> createState() => _RidesPageState();
}

class _RidesPageState extends State<RidesPage> {
  String _filter = 'open';
  @override
  Widget build(BuildContext context) => Loader<List<RideSummary>>(
        load: (api) => api.allRides(),
        builder: (context, rides, reload) {
          final shown = [
            for (final r in rides)
              if (_filter == 'all' ||
                  (_filter == 'open' && r.status.isOpen) ||
                  (_filter == 'attention' && (r.status == RideStatus.searching || r.status == RideStatus.noDriver)))
                r
          ];
          return Scaffold(
            appBar: AppBar(title: const Text('Rides'), actions: [
              IconButton(tooltip: 'Reload', onPressed: reload, icon: const Icon(Icons.refresh)),
            ]),
            body: ListView(padding: const EdgeInsets.all(20), children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'attention', label: Text('Need a chauffeur')),
                  ButtonSegment(value: 'open', label: Text('Open')),
                  ButtonSegment(value: 'all', label: Text('All')),
                ],
                selected: {_filter},
                onSelectionChanged: (s) => setState(() => _filter = s.first),
              ),
              const SizedBox(height: 16),
              if (shown.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No rides here.')),
              for (final r in shown)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    key: Key('ride-${r.id}'),
                    title: Text(r.title),
                    subtitle: Text('${r.category.label} · ${TorontoTime.format(r.pickupAt)} · ${formatCad(r.amountDue)}'
                        '${r.note == null ? '' : '\nGuest\'s note: ${r.note}'}'),
                    isThreeLine: r.note != null,
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      StatusPill(r.status),
                      if (r.status == RideStatus.searching || r.status == RideStatus.noDriver || r.status == RideStatus.offered)
                        IconButton(
                          key: Key('dispatch-${r.id}'),
                          tooltip: 'Send out again',
                          icon: const Icon(Icons.send_outlined),
                          onPressed: () => runAction(context, () async {
                            final s = await ApiScope.of(context).dispatch(r.id);
                            await reload();
                            if (s == RideStatus.noDriver) throw const ApiException('Nobody new is free for this ride.');
                          }, done: 'Sent out again.'),
                        ),
                      if (r.status == RideStatus.searching || r.status == RideStatus.noDriver || r.status == RideStatus.offered)
                        IconButton(
                          key: Key('choose-${r.id}'),
                          tooltip: 'Choose a chauffeur',
                          icon: const Icon(Icons.person_search_outlined),
                          onPressed: () => _choose(context, r, reload),
                        ),
                      if (r.status.customerCanCancel)
                        IconButton(
                          key: Key('cancel-${r.id}'),
                          tooltip: 'Cancel',
                          icon: const Icon(Icons.cancel_outlined),
                          onPressed: () => _cancel(context, r, reload),
                        ),
                    ]),
                  ),
                ),
            ]),
          );
        },
      );

  Future<void> _choose(BuildContext context, RideSummary r, Future<void> Function() reload) async {
    final m = ScaffoldMessenger.of(context);
    final done = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => ChooseChauffeurScreen(ride: r)));
    if (done == null) return;
    await reload();
    m
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(done, key: const Key('offered'))));
  }

  Future<void> _cancel(BuildContext context, RideSummary r, Future<void> Function() reload) async {
    final api = ApiScope.of(context);
    await runAction(context, () async {
      final terms = await api.cancelTerms(r.id);
      if (!context.mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Cancel this ride for the customer?'),
          content: Text(terms.message),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
            FilledButton(key: const Key('confirm-cancel'), onPressed: () => Navigator.pop(c, true),
                child: Text(terms.fee == 0 ? 'Cancel ride' : 'Cancel, fee ${formatCad(terms.fee)}')),
          ],
        ),
      );
      if (ok != true) return;
      await api.cancel(r.id, terms.fee, reason: 'Cancelled by the desk');
      await reload();
    });
  }
}
