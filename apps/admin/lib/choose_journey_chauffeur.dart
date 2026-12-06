import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';

/// The desk gives one car of a booked journey to a chauffeur it chooses. Only chauffeurs the database says can take
/// it are listed (approved, a car of the class, documents in order, free then). Pops with the sentence to show.
class ChooseJourneyChauffeurScreen extends StatefulWidget {
  const ChooseJourneyChauffeurScreen({super.key, required this.journey});
  final Journey journey;
  @override
  State<ChooseJourneyChauffeurScreen> createState() => _ChooseJourneyChauffeurScreenState();
}

class _ChooseJourneyChauffeurScreenState extends State<ChooseJourneyChauffeurScreen> {
  int _round = 0;
  bool _busy = false;
  String? _error;

  Future<void> _offer(JourneyCandidate c) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final already = await ApiScope.of(context).offerJourney(widget.journey.id, c.chauffeurId);
      if (!mounted) return;
      Navigator.of(
        context,
      ).pop(already ? '${c.name} already has this journey.' : 'Asked ${c.name}. They answer in their Partner app.');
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
    final j = widget.journey;
    return Scaffold(
      appBar: AppBar(title: const Text('Choose a chauffeur')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('${j.occasion.label} · ${j.title}', style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(
            [
              TorontoTime.format(j.startsAt),
              if (j.category != null) j.category!.label,
              '${j.carsOpen} of ${j.vehicles} ${j.vehicles == 1 ? 'car' : 'cars'} still to give',
            ].join(' · '),
          ),
          const SizedBox(height: 8),
          const Text(
            'The chauffeur you choose is asked in their Partner app and drives one car. Until they accept, the car '
            'is held for them; if they decline, choose someone else.',
            style: TextStyle(color: Palette.muted),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                key: const Key('journey-offer-error'),
                style: const TextStyle(color: Palette.danger),
              ),
            ),
          const SizedBox(height: 12),
          Loader<List<JourneyCandidate>>(
            key: ValueKey('journey-candidates-$_round'),
            load: (api) => api.journeyCandidates(j.id),
            builder: (context, list, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (list.isEmpty)
                  const Text(
                    'Nobody can take this journey now: no approved chauffeur with a car of this class and documents '
                    'in order is free then.',
                    key: Key('no-journey-candidates'),
                  ),
                for (final c in list)
                  ListTile(
                    key: Key('journey-candidate-${c.chauffeurId}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(c.name),
                    subtitle: Text(c.facts),
                    trailing: FilledButton(
                      key: Key('ask-${c.chauffeurId}'),
                      style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                      onPressed: _busy || c.pending ? null : () => _offer(c),
                      child: Text(c.pending ? 'Has it' : 'Ask'),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
