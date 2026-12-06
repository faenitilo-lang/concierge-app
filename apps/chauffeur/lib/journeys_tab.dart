import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// Bespoke journeys the desk asked this chauffeur to drive: accept or decline; then what was accepted, and what the
/// desk took back lately (with why). The database decides; the buttons only ask.
class JourneysTab extends StatefulWidget {
  const JourneysTab({super.key});
  @override
  State<JourneysTab> createState() => _JourneysTabState();
}

class _JourneysTabState extends State<JourneysTab> {
  List<JourneyOffer>? _offers;
  Object? _error;
  String? _notice;
  final _busy = <String>{};

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_offers == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final o = await _api.myJourneyOffers();
      if (mounted) {
        setState(() {
          _offers = o;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _answer(JourneyOffer o, bool accept) async {
    if (_busy.contains(o.id)) return;
    String? reason;
    if (!accept) {
      final text = TextEditingController();
      final why = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Decline this journey?'),
          content: TextField(key: const Key('journey-decline-reason'), controller: text, maxLength: 300,
              decoration: const InputDecoration(labelText: 'Why (optional; the desk sees it)')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Back')),
            FilledButton(key: const Key('confirm-journey-decline'), onPressed: () => Navigator.pop(c, text.text),
                child: const Text('Decline')),
          ],
        ),
      );
      if (why == null || !mounted) return;
      reason = why.trim().isEmpty ? null : why.trim();
    }
    setState(() {
      _busy.add(o.id);
      _notice = null;
    });
    try {
      await _api.answerJourney(o.id, accept, reason: reason);
      if (mounted) {
        setState(() => _notice = accept ? 'Accepted. The customer sees your name and car.' : 'Declined. The desk is told.');
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(o.id));
      await _load();
    }
  }

  Widget _card(JourneyOffer o) {
    final busy = _busy.contains(o.id);
    final (statusText, colour) = switch (o.status) {
      CrewStatus.offered => ('The desk asks you to drive this. Answer soon.', Palette.gold),
      CrewStatus.accepted => ('You are driving this journey.', Palette.ok),
      CrewStatus.withdrawn => ('Taken back by the desk: ${o.withdrawnReason ?? 'no reason given'}', Palette.danger),
      CrewStatus.declined => ('You declined.', Palette.muted),
    };
    return Card(
      key: Key('journey-${o.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(o.title, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(o.when, style: const TextStyle(fontSize: 13)),
          Text('${o.occasion.label} for ${o.customerFirstName ?? 'the customer'} · ${o.party}',
              style: const TextStyle(fontSize: 13)),
          Text('Pickup: ${o.pickup.address}', style: const TextStyle(color: Palette.muted, fontSize: 13)),
          if (o.dropoff != null)
            Text('Drop-off: ${o.dropoff!.address}', style: const TextStyle(color: Palette.muted, fontSize: 13)),
          if (o.car != null) Text('Your car: ${o.car}', style: const TextStyle(fontSize: 13)),
          if (o.crew.isNotEmpty)
            Text('Also driving: ${o.crew.join(', ')}', key: Key('journey-crew-${o.id}'), style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 6),
          Text('“${o.notes}”', style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic)),
          const SizedBox(height: 6),
          Text(statusText, key: Key('journey-status-${o.id}'), style: TextStyle(fontSize: 13, color: colour)),
          if (o.status == CrewStatus.offered) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              FilledButton(key: Key('journey-accept-${o.id}'), style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                  onPressed: busy ? null : () => _answer(o, true), child: const Text('Accept')),
              OutlinedButton(key: Key('journey-decline-${o.id}'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
                  onPressed: busy ? null : () => _answer(o, false), child: const Text('Decline')),
            ]),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _offers;
    if (list == null) {
      return _error != null ? ErrorPanel(_error!, onRetry: _load) : const Center(child: CircularProgressIndicator());
    }
    Widget section(String title, List<JourneyOffer> l, String empty) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(padding: const EdgeInsets.only(top: 16, bottom: 8), child: Eyebrow(title)),
            if (l.isEmpty) Text(empty, style: const TextStyle(color: Palette.muted)),
            for (final o in l) _card(o),
          ],
        );
    final taken = [for (final o in list) if (o.status == CrewStatus.withdrawn) o];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        if (_notice != null)
          Padding(padding: const EdgeInsets.only(top: 8),
              child: Text(_notice!, key: const Key('journeys-notice'), style: const TextStyle(color: Palette.gold))),
        section('To answer', [for (final o in list) if (o.status == CrewStatus.offered) o], 'Nothing to answer.'),
        section('Accepted', [for (final o in list) if (o.status == CrewStatus.accepted) o], 'No journeys accepted.'),
        if (taken.isNotEmpty) section('Taken back', taken, ''),
        const SizedBox(height: 12),
        const StandInNote('The desk arranges the day with you. Nothing is paid in the app yet.'),
      ]),
    );
  }
}
