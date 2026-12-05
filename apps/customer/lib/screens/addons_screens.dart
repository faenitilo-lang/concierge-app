import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

/// A ride's add-ons on its page: what was asked for and where each stands, cancelling (when it is still free), and
/// adding another while the ride has not begun.
class RideAddonsSection extends StatefulWidget {
  const RideAddonsSection({super.key, required this.rideId});
  final String rideId;
  @override
  State<RideAddonsSection> createState() => _RideAddonsSectionState();
}

class _RideAddonsSectionState extends State<RideAddonsSection> {
  RideAddons? _addons;
  ApiException? _error;
  String? _notice;
  final _busy = <String>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_addons == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final a = await ApiScope.of(context).addonsForRide(widget.rideId);
      if (mounted) {
        setState(() {
          _addons = a;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _add() async {
    final sent = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => AddAddonScreen(rideId: widget.rideId, options: _addons!.options)));
    if (sent == true) {
      setState(() => _notice = 'Sent. The partner answers in the app; you see it here.');
      await _load();
    }
  }

  Future<void> _cancel(RideAddon a) async {
    if (_busy.contains(a.id)) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Cancel ${a.title}?'),
        content: Text(a.cancelMessage ?? ''),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          FilledButton(key: const Key('confirm-cancel-addon'), onPressed: () => Navigator.pop(c, true),
              child: const Text('Cancel it')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy.add(a.id);
      _notice = null;
    });
    try {
      await ApiScope.of(context).cancelAddon(a.id);
      if (mounted) setState(() => _notice = 'Cancelled.');
    } on ApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(a.id));
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = _addons;
    if (a == null) {
      // A server without add-ons says nothing; any other failure can be tried again.
      if (_error == null || _error!.notSetUp) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 20),
        child: Row(children: [
          Expanded(child: Text(_error!.message, key: const Key('addons-error'), style: const TextStyle(color: Palette.muted))),
          TextButton(onPressed: _load, child: const Text('Try again')),
        ]),
      );
    }
    if (!a.canAdd && a.addons.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Eyebrow('Add-ons'),
        if (_notice != null)
          Padding(padding: const EdgeInsets.only(bottom: 8),
              child: Text(_notice!, key: const Key('addons-notice'), style: const TextStyle(color: Palette.gold))),
        for (final x in a.addons)
          Card(
            key: Key('addon-${x.id}'),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(x.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text('${x.providerName ?? x.category.label} · ${formatCad(x.totalMinor)}',
                    style: const TextStyle(color: Palette.muted, fontSize: 13)),
                Text(x.when, style: const TextStyle(fontSize: 13)),
                Text(x.where, style: const TextStyle(color: Palette.muted, fontSize: 13)),
                const SizedBox(height: 6),
                Text(x.statusText, key: Key('addon-status-${x.id}'),
                    style: TextStyle(fontSize: 13, color: switch (x.status) {
                      AddonStatus.accepted || AddonStatus.completed => Palette.ok,
                      AddonStatus.requested => Palette.gold,
                      _ => Palette.muted,
                    })),
                if (x.status.isOpen && !x.canCancel && x.cancelMessage != null)
                  Text(x.cancelMessage!, key: Key('addon-late-${x.id}'),
                      style: const TextStyle(color: Palette.muted, fontSize: 12)),
                if (x.canCancel)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(key: Key('cancel-addon-${x.id}'),
                        onPressed: _busy.contains(x.id) ? null : () => _cancel(x), child: const Text('Cancel')),
                  ),
              ]),
            ),
          ),
        if (a.canAdd && a.options.isNotEmpty)
          OutlinedButton.icon(key: const Key('add-addon'), onPressed: _add, icon: const Icon(Icons.add),
              label: Text('Add to this ride (${a.options.length} available)')),
        if (a.canAdd && a.options.isEmpty)
          const Text('No add-ons are available for this ride\'s time.', key: Key('no-addons'),
              style: TextStyle(color: Palette.muted)),
        const SizedBox(height: 8),
        const StandInNote('Add-ons are not charged yet: the price is recorded with your ride.'),
      ]),
    );
  }
}

/// Choose an add-on for a ride, see when it happens and its price with tax, and ask the partner.
class AddAddonScreen extends StatefulWidget {
  const AddAddonScreen({super.key, required this.rideId, required this.options});
  final String rideId;
  final List<AddonOption> options;
  @override
  State<AddAddonScreen> createState() => _AddAddonScreenState();
}

class _AddAddonScreenState extends State<AddAddonScreen> {
  late List<AddonOption> _options = widget.options;
  AddonOption? _chosen;
  final _note = TextEditingController();
  String? _error;
  bool _busy = false;

  /// Kept across retries of the same request, so a lost answer sent again is not a second request.
  String _key = const Uuid().v4();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _choose(AddonOption o) {
    if (_chosen?.id == o.id) return;
    setState(() {
      _chosen = o;
      _error = null;
      _key = const Uuid().v4();
    });
  }

  Future<void> _send() async {
    final o = _chosen;
    if (_busy || o == null) return;
    final problem = addonNoteProblem(_note.text);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = ApiScope.of(context);
    try {
      await api.requestAddon(widget.rideId, o.id, _note.text.trim(), _key, o.totalMinor);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
      // Prices and who is free may have changed: read the options again (the chosen one stays if it is there).
      try {
        final fresh = await api.addonsForRide(widget.rideId);
        if (!mounted) return;
        setState(() {
          _options = fresh.options;
          final again = _options.where((x) => x.id == o.id).firstOrNull;
          if (again == null || again.totalMinor != o.totalMinor) _key = const Uuid().v4();
          _chosen = again;
        });
      } on ApiException {
        // The refusal above is what matters.
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = _chosen;
    return Scaffold(
      appBar: AppBar(title: const Text('Add to this ride')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        const Text('The partner has a day to answer (less when the ride is soon). You can cancel for free while '
            'they decide, and until a day before it starts once they accept.', style: TextStyle(color: Palette.muted)),
        const SizedBox(height: 12),
        if (_options.isEmpty) const Text('Nothing is available for this ride\'s time any more.'),
        for (final x in _options)
          Card(
            key: Key('option-${x.id}'),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: o?.id == x.id ? Palette.gold : Colors.transparent, width: 1.5),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _choose(x),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(x.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text('${x.providerName} · ${x.category.label}', style: const TextStyle(color: Palette.muted, fontSize: 13)),
                  if (x.description.isNotEmpty) Text(x.description, style: const TextStyle(fontSize: 13)),
                  const SizedBox(height: 4),
                  Text(windowText(x.startsAt, x.endsAt), style: const TextStyle(fontSize: 13)),
                  Text(x.place.line, style: const TextStyle(color: Palette.muted, fontSize: 12)),
                  const SizedBox(height: 4),
                  Text(x.priceText, key: Key('option-price-${x.id}')),
                ]),
              ),
            ),
          ),
        if (o != null) ...[
          const SizedBox(height: 12),
          TextField(key: const Key('addon-note'), controller: _note, maxLength: 300, maxLines: 2,
              decoration: const InputDecoration(labelText: 'A note for the partner (optional)')),
        ],
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, key: const Key('addon-error'), style: const TextStyle(color: Palette.danger))),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('ask-addon'),
          onPressed: o == null || _busy ? null : _send,
          child: Text(o == null ? 'Choose an add-on' : _busy ? 'Sending…' : 'Ask ${o.providerName} · ${formatCad(o.totalMinor)}'),
        ),
        const SizedBox(height: 8),
        const StandInNote('Nothing is charged yet: the price is recorded with your ride.'),
      ]),
    );
  }
}
