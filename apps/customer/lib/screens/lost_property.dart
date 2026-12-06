import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// One report as the customer reads it: what they left, where it stands, and the answer.
class LostItemTile extends StatelessWidget {
  const LostItemTile({super.key, required this.item, this.showRide = false});
  final LostItem item;
  final bool showRide;
  @override
  Widget build(BuildContext context) => Card(
        key: Key('lost-${item.id}'),
        margin: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(item.description, style: const TextStyle(fontWeight: FontWeight.w600))),
              Text(item.status.label, key: Key('lost-status-${item.id}'), style: const TextStyle(color: Palette.muted)),
            ]),
            if (showRide)
              Text('${item.title} · ${TorontoTime.format(item.pickupAt)}', key: Key('lost-ride-${item.id}'),
                  style: const TextStyle(color: Palette.muted, fontSize: 13)),
            const SizedBox(height: 6),
            Text(item.customerSentence, key: Key('lost-says-${item.id}')),
          ]),
        ),
      );
}

/// On a finished ride's page: "Left something in the car?" for 30 days after the ride, with what was reported.
class RideLostSection extends StatefulWidget {
  const RideLostSection({super.key, required this.ride});
  final RideDetail ride;
  @override
  State<RideLostSection> createState() => _RideLostSectionState();
}

class _RideLostSectionState extends State<RideLostSection> {
  List<LostItem>? _items;
  final _text = TextEditingController();
  bool _busy = false, _started = false;
  String? _error, _done;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started && widget.ride.summary.status == RideStatus.completed) {
      _started = true;
      _load();
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final all = await ApiScope.of(context).myLostItems();
      if (mounted) setState(() => _items = [for (final x in all) if (x.rideId == widget.ride.summary.id) x]);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _send() async {
    if (_busy) return;
    final problem = lostReportProblem(_text.text);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
      _done = null;
    });
    try {
      final already = await ApiScope.of(context).reportLostItem(widget.ride.summary.id, _text.text.trim());
      _text.clear();
      _done = already
          ? 'You already reported this. It is below.'
          : 'Sent. We asked ${widget.ride.chauffeurName ?? 'your chauffeur'} to look.';
      await _load();
    } on ApiException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final until = widget.ride.lostUntil, items = _items ?? const <LostItem>[];
    if (until == null && items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Eyebrow('Left something in the car?'),
        for (final x in items) LostItemTile(item: x),
        if (until != null) ...[
          TextField(
            key: const Key('lost-text'),
            controller: _text,
            maxLength: lostTextMax,
            maxLines: 3,
            minLines: 1,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: 'What did you leave, and where in the car?'),
          ),
          if (_error != null)
            Padding(padding: const EdgeInsets.only(bottom: 8),
                child: Text(_error!, key: const Key('lost-error'), style: const TextStyle(color: Palette.danger))),
          if (_done != null)
            Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_done!, key: const Key('lost-done'))),
          OutlinedButton(
            key: const Key('lost-send'),
            onPressed: _busy ? null : _send,
            child: Text(_busy ? 'Sending…' : 'Ask the chauffeur to look'),
          ),
          const SizedBox(height: 6),
          Text(
            'You can report it until ${TorontoTime.format(until)}. Your chauffeur sees what you left and your first '
            'name, never your phone number or email; the desk arranges the return with you.',
            key: const Key('lost-until'),
            style: const TextStyle(color: Palette.muted, fontSize: 13),
          ),
        ],
      ]),
    );
  }
}

/// Account > Lost property: every report, newest first (closed ones for 90 days).
class LostPropertyScreen extends StatefulWidget {
  const LostPropertyScreen({super.key});
  @override
  State<LostPropertyScreen> createState() => _LostPropertyScreenState();
}

class _LostPropertyScreenState extends State<LostPropertyScreen> {
  List<LostItem>? _items;
  Object? _error;
  bool _started = false;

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
      final items = await ApiScope.of(context).myLostItems();
      if (mounted) {
        setState(() {
          _items = items;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Lost property')),
      body: items == null
          ? (_error != null ? ErrorPanel(_error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(20), children: [
                if (items.isEmpty)
                  const Text('Nothing reported. If you leave something in a car, say so on that ride\'s page.',
                      key: Key('no-lost'))
                else
                  for (final x in items) LostItemTile(item: x, showRide: true),
              ]),
            ),
    );
  }
}
