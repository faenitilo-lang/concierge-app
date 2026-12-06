import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// One ride the chauffeur is driving: where, who, and the one next step.
class DriveScreen extends StatefulWidget {
  const DriveScreen({super.key, required this.rideId});
  final String rideId;
  @override
  State<DriveScreen> createState() => _DriveScreenState();
}

class _DriveScreenState extends State<DriveScreen> {
  RideDetail? _ride;
  Object? _loadError;
  String? _error;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ride == null && _loadError == null) _load();
  }

  Future<void> _load() async {
    try {
      final d = await ApiScope.of(context).rideDetail(widget.rideId);
      if (mounted) setState(() => _ride = d);
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _step(RideStatus to) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ApiScope.of(context).advance(widget.rideId, to);
      await _load();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _giveBack() async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Give this ride back?'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('It is offered to another chauffeur. Say why you cannot do it.'),
          const SizedBox(height: 12),
          TextField(key: const Key('reason'), controller: reason, decoration: const InputDecoration(labelText: 'Reason')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          FilledButton(key: const Key('confirm-give-back'), onPressed: () => Navigator.pop(c, true), child: const Text('Give it back')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ApiScope.of(context).withdraw(widget.rideId, reason.text.trim());
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _ride;
    if (r == null) {
      return Scaffold(appBar: AppBar(), body: _loadError != null
          ? ErrorPanel(_loadError!, onRetry: _load) : const Center(child: CircularProgressIndicator()));
    }
    final s = r.summary;
    final next = s.status.chauffeurNext;
    return Scaffold(
      appBar: AppBar(title: Text(s.category.label)),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        Align(alignment: Alignment.centerLeft, child: StatusPill(s.status)),
        const SizedBox(height: 14),
        Text(TorontoTime.format(s.pickupAt), style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text('${r.customerFirstName ?? 'Your guest'} · ${r.passengers} passenger${r.passengers == 1 ? '' : 's'}'
            ' · ${r.bags} bag${r.bags == 1 ? '' : 's'}', key: const Key('guest'), style: const TextStyle(color: Palette.muted)),
        const SizedBox(height: 20),
        Card(child: Column(children: [
          ListTile(leading: const Icon(Icons.trip_origin), title: Text(s.pickup.label), subtitle: Text(s.pickup.address)),
          if (s.dropoff != null)
            ListTile(leading: const Icon(Icons.place_outlined), title: Text(s.dropoff!.label), subtitle: Text(s.dropoff!.address)),
          if (s.hourly) ListTile(leading: const Icon(Icons.timer_outlined), title: Text('${s.hours} hours, by the hour')),
        ])),
        if (s.note != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Card(
              child: ListTile(
                key: const Key('drive-note'),
                leading: const Icon(Icons.sticky_note_2_outlined),
                title: const Text('Guest\'s note'),
                subtitle: Text(s.note!),
              ),
            ),
          ),
        if (r.vehicle != null) Padding(padding: const EdgeInsets.only(top: 10),
            child: Text('Your car: ${r.vehicle!.line}', style: const TextStyle(color: Palette.muted))),
        const SizedBox(height: 20),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, key: const Key('drive-error'), style: const TextStyle(color: Palette.danger))),
        if (next != null)
          FilledButton(key: const Key('next-step'), onPressed: _busy ? null : () => _step(next.to),
              child: Text(_busy ? 'One moment…' : next.action)),
        if (s.status == RideStatus.completed) const Text('Completed. Thank you.', key: Key('done')),
        if (s.status == RideStatus.accepted || s.status == RideStatus.enRoute || s.status == RideStatus.arrived) ...[
          const SizedBox(height: 10),
          TextButton(key: const Key('give-back'), onPressed: _busy ? null : _giveBack, child: const Text('I cannot do this ride')),
        ],
      ]),
    );
  }
}
