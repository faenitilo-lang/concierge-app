import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'pickers.dart';

/// A host's stays and charters: new requests to accept or decline before the deadline, upcoming ones (which the host
/// can cancel only with a reason the guest reads), and the last 30 days.
class StaysTab extends StatefulWidget {
  const StaysTab({super.key});
  @override
  State<StaysTab> createState() => _StaysTabState();
}

class _StaysTabState extends State<StaysTab> {
  HostDesk? _desk;
  Object? _error;
  String? _notice;
  final _busy = <String>{};

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_desk == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final d = await _api.myHostDesk();
      if (mounted) {
        setState(() {
          _desk = d;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(String id, Future<void> Function() call, String done) async {
    if (_busy.contains(id)) return;
    setState(() {
      _busy.add(id);
      _notice = null;
    });
    try {
      await call();
      if (mounted) setState(() => _notice = done);
    } on ApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
      await _load();
    }
  }

  Future<String?> _reason(String title, String hint, String key, String confirm) {
    final text = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: TextField(key: Key(key), controller: text, maxLength: 300, autofocus: true,
            decoration: InputDecoration(labelText: hint)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Back')),
          FilledButton(key: Key('confirm-$key'), onPressed: () => Navigator.pop(c, text.text), child: Text(confirm)),
        ],
      ),
    );
  }

  Future<void> _decline(StayBooking b) async {
    final why = await _reason('Decline this request?', 'Why (optional; the guest sees it)', 'decline-reason', 'Decline');
    if (why == null) return;
    await _run(b.id, () => _api.respondStay(b.id, false, reason: why.trim().isEmpty ? null : why.trim()), 'Declined.');
  }

  Future<void> _cancel(StayBooking b) async {
    final why = await _reason('Cancel this booking?', 'Why (the guest sees it)', 'cancel-reason', 'Cancel it');
    if (why == null) return;
    await _run(b.id, () => _api.cancelStay(b.id, 0, reason: why), 'Cancelled. The guest is told why.');
  }

  Widget _card(StayBooking b) {
    final busy = _busy.contains(b.id);
    return Card(
      key: Key('stay-${b.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(b.title, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(b.when, style: const TextStyle(fontSize: 13)),
          Text('${b.guestFirstName ?? 'A guest'} · ${b.guestsText} · ${formatCad(b.total)}',
              key: Key('stay-who-${b.id}'), style: const TextStyle(fontSize: 13)),
          if (b.note != null) Text('“${b.note}”', style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic)),
          const SizedBox(height: 6),
          Text(b.hostStatusText, key: Key('stay-status-${b.id}'),
              style: TextStyle(fontSize: 13, color: b.status == StayStatus.accepted ? Palette.ok : Palette.gold)),
          if (b.status == StayStatus.requested) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              FilledButton(key: Key('accept-stay-${b.id}'), style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                  onPressed: busy ? null : () => _run(b.id, () => _api.respondStay(b.id, true),
                      'Accepted. The guest is given the address.'),
                  child: const Text('Accept')),
              OutlinedButton(key: Key('decline-stay-${b.id}'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
                  onPressed: busy ? null : () => _decline(b), child: const Text('Decline')),
            ]),
          ],
          if (b.status == StayStatus.accepted)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(key: Key('cancel-stay-${b.id}'), onPressed: busy ? null : () => _cancel(b),
                  child: const Text('Cancel the booking')),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _desk;
    if (d == null) {
      return _error != null ? ErrorPanel(_error!, onRetry: _load) : const Center(child: CircularProgressIndicator());
    }
    Widget section(String title, List<StayBooking> list, String empty) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(padding: const EdgeInsets.only(top: 16, bottom: 8), child: Eyebrow(title)),
            if (list.isEmpty) Text(empty, style: const TextStyle(color: Palette.muted)),
            for (final b in list) _card(b),
          ],
        );
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        if (_notice != null)
          Padding(padding: const EdgeInsets.only(top: 8),
              child: Text(_notice!, key: const Key('stays-notice'), style: const TextStyle(color: Palette.gold))),
        if (d.missing.isNotEmpty) HostMissingNote(d.missing),
        section('New requests', d.waiting, 'No new requests.'),
        section('Upcoming', d.upcoming, 'Nothing booked.'),
        if (d.past.isNotEmpty) section('Last 30 days', d.past, ''),
        const SizedBox(height: 12),
        const StandInNote('Nothing is charged yet: the guest\'s total is recorded and paid out later.'),
      ]),
    );
  }
}

/// What the desk still has to approve before guests see this host's places.
class HostMissingNote extends StatelessWidget {
  const HostMissingNote(this.missing, {super.key});
  final List<String> missing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text('Guests do not see your places until these are approved: ${missing.join(', ')}. '
            'Upload them in Documents.', key: const Key('host-missing'), style: const TextStyle(color: Palette.danger)),
      );
}

/// A host's places: add one, change one, switch one off, and take days off sale.
class PlacesTab extends StatefulWidget {
  const PlacesTab({super.key, this.pickers = const Pickers()});
  final Pickers pickers;
  @override
  State<PlacesTab> createState() => _PlacesTabState();
}

class _PlacesTabState extends State<PlacesTab> {
  HostDesk? _desk;
  Object? _error;
  String? _notice;
  final _busy = <String>{};

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_desk == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final d = await _api.myHostDesk();
      if (mounted) {
        setState(() {
          _desk = d;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _edit([Listing? l]) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ListingFormScreen(listing: l)));
    if (saved == true) {
      setState(() => _notice = l == null ? 'Added.' : 'Saved.');
      await _load();
    }
  }

  Future<void> _call(String id, Future<void> Function() call, String done) async {
    if (_busy.contains(id)) return;
    setState(() {
      _busy.add(id);
      _notice = null;
    });
    try {
      await call();
      if (mounted) setState(() => _notice = done);
    } on ApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
      await _load();
    }
  }

  Future<void> _block(Listing l) async {
    final today = TorontoTime.today();
    final range = await widget.pickers.days(context, DateTime(today.year, today.month, today.day));
    if (range == null || !mounted) return;
    final first = DateTime.utc(range.start.year, range.start.month, range.start.day);
    final last = DateTime.utc(range.end.year, range.end.month, range.end.day);
    final note = await showDialog<String>(
        context: context, builder: (_) => _BlockDialog(DayRange(firstDay: first, lastDay: last)));
    if (note == null) return;
    final text = note.trim();
    await _call(l.id, () => _api.blockDates(l.id, first, last, note: text.isEmpty ? null : text), 'Blocked.');
  }

  Widget _card(Listing l) {
    final busy = _busy.contains(l.id);
    return Card(
      key: Key('listing-${l.id}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          key: Key('edit-listing-${l.id}'),
          title: Text(l.title),
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${l.kind.label} · ${l.area} · ${l.priceText}'),
            Text(l.summary, style: const TextStyle(fontSize: 12)),
            Text(l.standing, key: Key('listing-standing-${l.id}'),
                style: TextStyle(color: l.live ? Palette.ok : Palette.gold, fontSize: 12)),
          ]),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _edit(l),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final b in l.blocks)
              Row(key: Key('block-${b.id}'), children: [
                const Icon(Icons.block, size: 16, color: Palette.muted),
                const SizedBox(width: 8),
                Expanded(child: Text(b.note == null ? b.text : '${b.text} · ${b.note}',
                    style: const TextStyle(fontSize: 13))),
                TextButton(key: Key('unblock-${b.id}'),
                    onPressed: busy ? null : () => _call(l.id, () => _api.unblockDates(b.id!), 'Those days are open again.'),
                    child: const Text('Open')),
              ]),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(key: Key('block-days-${l.id}'), onPressed: busy ? null : () => _block(l),
                  icon: const Icon(Icons.event_busy_outlined, size: 18), label: const Text('Block days')),
            ),
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _desk;
    if (d == null) {
      return _error != null ? ErrorPanel(_error!, onRetry: _load) : const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 32), children: [
        if (_notice != null)
          Padding(padding: const EdgeInsets.only(bottom: 8),
              child: Text(_notice!, key: const Key('places-notice'), style: const TextStyle(color: Palette.gold))),
        if (d.missing.isNotEmpty) HostMissingNote(d.missing),
        if (d.listings.isEmpty)
          const Padding(padding: EdgeInsets.only(top: 8),
              child: Text('No places yet. Add a villa, a private residence or a yacht guests can ask to book.',
                  style: TextStyle(color: Palette.muted))),
        for (final l in d.listings) _card(l),
        const SizedBox(height: 12),
        FilledButton.icon(key: const Key('add-listing'), onPressed: _edit, icon: const Icon(Icons.add),
            label: const Text('Add a place')),
        const SizedBox(height: 8),
        const Text('Guests ask; nothing is booked until you accept. A change applies to requests made afterwards: '
            'what guests already asked for keeps its price and terms.', style: TextStyle(color: Palette.muted, fontSize: 12)),
      ]),
    );
  }
}

/// Confirms the days to block, with an optional note: the note when confirmed (maybe empty), null when not.
class _BlockDialog extends StatefulWidget {
  const _BlockDialog(this.range);
  final DayRange range;
  @override
  State<_BlockDialog> createState() => _BlockDialogState();
}

class _BlockDialogState extends State<_BlockDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Block ${widget.range.text}?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Guests cannot ask for these days.'),
          TextField(key: const Key('block-note'), controller: _note, maxLength: 120,
              decoration: const InputDecoration(labelText: 'A note for yourself (optional)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back')),
          FilledButton(key: const Key('confirm-block'), onPressed: () => Navigator.pop(context, _note.text),
              child: const Text('Block')),
        ],
      );
}

/// Add a place, or change one.
class ListingFormScreen extends StatefulWidget {
  const ListingFormScreen({super.key, this.listing});
  final Listing? listing;
  @override
  State<ListingFormScreen> createState() => _ListingFormScreenState();
}

class _ListingFormScreenState extends State<ListingFormScreen> {
  late final ListingDraft _d = widget.listing == null ? ListingDraft() : ListingDraft.of(widget.listing!);
  late final _title = TextEditingController(text: _d.title);
  late final _description = TextEditingController(text: _d.description);
  late final _area = TextEditingController(text: _d.area);
  late final _address = TextEditingController(text: _d.address);
  late final _price = TextEditingController(text: _d.price);
  late final _fee = TextEditingController(text: _d.fee);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_title, _description, _area, _address, _price, _fee]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    _d
      ..title = _title.text
      ..description = _description.text
      ..area = _area.text
      ..address = _address.text
      ..price = _price.text
      ..fee = _fee.text;
    final problem = listingProblem(_d);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ApiScope.of(context).saveListing(_d);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _numbers(String key, String label, int value, List<int> options, String Function(int) show,
          void Function(int) set) =>
      DropdownButtonFormField<int>(
        key: Key(key),
        initialValue: options.contains(value) ? value : null,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [for (final n in options) DropdownMenuItem(value: n, child: Text(show(n)))],
        onChanged: (n) => setState(() => set(n ?? value)),
      );

  @override
  Widget build(BuildContext context) {
    final k = _d.kind;
    final charter = k?.isCharter ?? false;
    final most = charter ? 12 : 30;
    return Scaffold(
      appBar: AppBar(title: Text(widget.listing == null ? 'Add a place' : 'Change the place')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        DropdownButtonFormField<ListingKind>(
          key: const Key('listing-kind'),
          initialValue: k,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Kind of place'),
          items: [for (final x in ListingKind.values) DropdownMenuItem(value: x, child: Text(x.label))],
          onChanged: (x) => setState(() {
            _d.kind = x;
            if (_d.minUnits > (x?.isCharter ?? false ? 12 : 30)) _d.minUnits = 1;
          }),
        ),
        if (k == ListingKind.yacht)
          const Padding(padding: EdgeInsets.only(top: 4),
              child: Text('Yachts need your vessel licence and operator\'s proficiency approved (Documents). '
                  'Guests book them by the hour from a start time.', style: TextStyle(color: Palette.muted, fontSize: 12))),
        TextField(key: const Key('listing-title'), controller: _title, maxLength: 80,
            decoration: const InputDecoration(labelText: 'Title guests see')),
        TextField(key: const Key('listing-description'), controller: _description, maxLength: 1000, maxLines: 4,
            decoration: const InputDecoration(labelText: 'What guests should know')),
        TextField(key: const Key('listing-area'), controller: _area, maxLength: 80,
            decoration: const InputDecoration(labelText: 'Where it is (a town or a neighbourhood)')),
        TextField(key: const Key('listing-address'), controller: _address, maxLength: 200,
            decoration: InputDecoration(labelText: charter ? 'Marina and berth' : 'Address',
                helperText: 'Given to the guest once you accept.')),
        _numbers('listing-guests', 'Guests at most', _d.maxGuests, [for (var i = 1; i <= 50; i++) i], (n) => '$n',
            (n) => _d.maxGuests = n),
        _numbers('listing-bedrooms', charter ? 'Cabins' : 'Bedrooms', _d.bedrooms, [for (var i = 0; i <= 30; i++) i],
            (n) => '$n', (n) => _d.bedrooms = n),
        TextField(key: const Key('listing-price'), controller: _price,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: 'Price ${k?.perUnit ?? 'a night'} before tax (CA\$)')),
        TextField(key: const Key('listing-fee'), controller: _fee,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: '${k?.feeLabel ?? 'Cleaning'} fee, once per booking (CA\$)')),
        _numbers('listing-min', charter ? 'Shortest charter' : 'Shortest stay', _d.minUnits,
            [for (var i = 1; i <= most; i++) i], (n) => charter ? (n == 1 ? '1 hour' : '$n hours') : (n == 1 ? '1 night' : '$n nights'),
            (n) => _d.minUnits = n),
        _numbers('listing-notice', 'Notice you need', _d.noticeHours, listingNotices, noticeText, (n) => _d.noticeHours = n),
        _numbers('listing-free-days', 'Free cancellation until', _d.freeCancelDays, listingFreeCancelDays,
            (n) => n == 0 ? 'It starts' : n == 1 ? '1 day before' : '$n days before', (n) => _d.freeCancelDays = n),
        _numbers('listing-late', 'Kept after that', _d.lateCancelPercent, listingLatePercents, (n) => '$n%',
            (n) => _d.lateCancelPercent = n),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('Guests read: ${cancelTermsText(_d.freeCancelDays, _d.lateCancelPercent)}',
              key: const Key('listing-terms'), style: const TextStyle(color: Palette.muted, fontSize: 12)),
        ),
        SwitchListTile(
          key: const Key('listing-active'),
          value: _d.active,
          onChanged: (v) => setState(() => _d.active = v),
          title: const Text('Shown to guests'),
        ),
        if (widget.listing?.hiddenByDesk ?? false)
          Text('Hidden by the desk: ${widget.listing!.hiddenNote ?? ''}', style: const TextStyle(color: Palette.danger)),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, key: const Key('listing-error'), style: const TextStyle(color: Palette.danger))),
        const SizedBox(height: 20),
        FilledButton(key: const Key('save-listing'), onPressed: _busy ? null : _save,
            child: Text(_busy ? 'Saving…' : 'Save')),
      ]),
    );
  }
}
