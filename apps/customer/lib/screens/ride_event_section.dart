import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// On a ride's page: the BottlesUp event it is for. When the desk changes the event's time or place, or takes it
/// down, the change is shown here for the customer to review; the ride itself is never changed by an event.
class RideEventSection extends StatefulWidget {
  const RideEventSection({super.key, required this.rideId, required this.pickupAt, required this.canChange});
  final String rideId;
  final DateTime pickupAt;

  /// The ride is still to come (an ended ride's event is only shown).
  final bool canChange;
  @override
  State<RideEventSection> createState() => _RideEventSectionState();
}

class _RideEventSectionState extends State<RideEventSection> {
  RideEventLink? _link;
  bool _loaded = false, _notSetUp = false, _busy = false;
  String? _error;

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) _load();
  }

  Future<void> _load() async {
    try {
      final l = await _api.rideEvent(widget.rideId);
      if (mounted) {
        setState(() {
          _link = l;
          _loaded = true;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _notSetUp = e.notSetUp;
          _error = e.notSetUp ? null : e.message;
        });
      }
    }
  }

  Future<void> _do(Future<void> Function() f) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
      await _load();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose() => _do(() async {
        final events = [for (final e in await _api.upcomingEvents()) if (e.isAround(widget.pickupAt)) e];
        if (!mounted) return;
        if (events.isEmpty) {
          setState(() => _error = 'No BottlesUp event is listed around the time of this ride.');
          return;
        }
        final chosen = await showDialog<BottlesUpEvent>(
          context: context,
          builder: (c) => SimpleDialog(
            title: const Text('Which event?'),
            children: [
              for (final e in events)
                SimpleDialogOption(
                  key: Key('pick-event-${e.id}'),
                  onPressed: () => Navigator.pop(c, e),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(e.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text('${e.venue} · ${e.whenText}', style: const TextStyle(color: Palette.muted)),
                  ]),
                ),
            ],
          ),
        );
        if (chosen != null) await _api.linkRideEvent(widget.rideId, chosen.id);
      });

  @override
  Widget build(BuildContext context) {
    if (!_loaded || _notSetUp) return const SizedBox.shrink();
    final l = _link;
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Eyebrow('BottlesUp event'),
        if (l == null && widget.canChange)
          TextButton.icon(
            key: const Key('link-event'),
            style: TextButton.styleFrom(alignment: Alignment.centerLeft, padding: EdgeInsets.zero),
            onPressed: _busy ? null : _choose,
            icon: const Icon(Icons.celebration_outlined, size: 18),
            label: const Text('Going to a BottlesUp event? Link it to this ride'),
          ),
        if (l == null && !widget.canChange) const Text('Not linked to an event.'),
        if (l != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.event.title, key: const Key('event-title'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text('${l.event.venue} · ${l.event.place.address}', style: const TextStyle(color: Palette.muted)),
                Text(l.event.whenText, style: const TextStyle(color: Palette.muted)),
                if (l.needsReview) ...[
                  const SizedBox(height: 10),
                  for (final c in l.changes)
                    Padding(padding: const EdgeInsets.only(bottom: 4),
                        child: Text(c, style: const TextStyle(color: Palette.gold))),
                  Text('Your ride has not changed. Check its time and destination, and cancel or book again if you need to.',
                      key: const Key('event-review')),
                ],
                if (widget.canChange) ...[
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    if (l.needsReview)
                      FilledButton(key: const Key('keep-ride-event'), style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                          onPressed: _busy ? null : () => _do(() => _api.keepRideForEvent(widget.rideId)),
                          child: const Text('Keep the ride as it is')),
                    OutlinedButton(key: const Key('unlink-event'), style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
                        onPressed: _busy ? null : () => _do(() => _api.unlinkRideEvent(widget.rideId)),
                        child: const Text('Not for this event')),
                  ]),
                ],
              ]),
            ),
          ),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 6),
              child: Text(_error!, key: const Key('event-error'), style: const TextStyle(color: Palette.danger))),
      ]),
    );
  }
}
