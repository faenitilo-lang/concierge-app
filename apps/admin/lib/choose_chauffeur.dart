import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';

/// The desk offers a ride to a chauffeur it chooses. Pops with the sentence to show once it is done.
class ChooseChauffeurScreen extends StatefulWidget {
  const ChooseChauffeurScreen({super.key, required this.ride});
  final RideSummary ride;
  @override
  State<ChooseChauffeurScreen> createState() => _ChooseChauffeurScreenState();
}

class _ChooseChauffeurScreenState extends State<ChooseChauffeurScreen> {
  int _round = 0;
  bool _busy = false;
  String? _error;

  Future<void> _offer(RideCandidate c) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final already = await ApiScope.of(context).offerRide(widget.ride.id, c.chauffeurId);
      if (!mounted) return;
      Navigator.of(context).pop(already ? '${c.name} already has the offer.' : 'Offered to ${c.name}.');
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _busy = false;
        _round++;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.ride;
    return Scaffold(
      appBar: AppBar(title: const Text('Choose a chauffeur')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Text(r.title, style: const TextStyle(fontWeight: FontWeight.w600)),
        Text('${r.category.label} · ${TorontoTime.format(r.pickupAt)}'),
        const SizedBox(height: 8),
        const Text('The ride is offered to the chauffeur you choose, in their Partner app; an offer waiting with '
            'someone else is withdrawn. If they do not answer in time, or decline, the ride goes back to the usual '
            'order.', style: TextStyle(color: Palette.muted)),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_error!, key: const Key('offer-error'), style: const TextStyle(color: Palette.danger)),
          ),
        const SizedBox(height: 12),
        Loader<List<RideCandidate>>(
          key: ValueKey('candidates-$_round'),
          load: (api) => api.rideCandidates(r.id),
          builder: (context, list, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (list.isEmpty)
              const Text('Nobody can take this ride now: no approved chauffeur with a car of this class is free then.',
                  key: Key('no-candidates')),
            for (final c in list)
              ListTile(
                key: Key('candidate-${c.chauffeurId}'),
                contentPadding: EdgeInsets.zero,
                title: Text(c.name),
                subtitle: Text('${c.car}\n${c.facts}'),
                isThreeLine: true,
                trailing: FilledButton(
                  key: Key('offer-${c.chauffeurId}'),
                  style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                  onPressed: _busy || c.pending ? null : () => _offer(c),
                  child: Text(c.pending ? 'Has the offer' : 'Offer'),
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}
