import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// A service partner's requests: new ones to accept or decline before the deadline, booked ones to mark done (or
/// withdraw from, with a reason), and the last 30 days.
class RequestsTab extends StatefulWidget {
  const RequestsTab({super.key});
  @override
  State<RequestsTab> createState() => _RequestsTabState();
}

class _RequestsTabState extends State<RequestsTab> {
  ServiceDesk? _desk;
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
      final d = await _api.myServiceDesk();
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

  /// Asks for a reason (null when the person goes back).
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

  Future<void> _decline(RideAddon a) async {
    final why = await _reason('Decline this request?', 'Why (optional; the customer sees it)', 'decline-reason', 'Decline');
    if (why == null) return;
    await _run(a.id, () => _api.respondAddon(a.id, false, reason: why.trim().isEmpty ? null : why.trim()), 'Declined.');
  }

  Future<void> _withdraw(RideAddon a) async {
    final why = await _reason('Withdraw from this booking?', 'Why (the customer sees it)', 'withdraw-reason', 'Withdraw');
    if (why == null) return;
    await _run(a.id, () => _api.cancelAddon(a.id, reason: why), 'Withdrawn. The customer is told why.');
  }

  Widget _card(RideAddon a) {
    final busy = _busy.contains(a.id);
    return Card(
      key: Key('request-${a.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(a.title, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(a.when, style: const TextStyle(fontSize: 13)),
          Text(a.where, style: const TextStyle(color: Palette.muted, fontSize: 13)),
          Text('For ${a.customerFirstName ?? 'the customer'} · ${formatCad(a.priceMinor)} + tax',
              style: const TextStyle(fontSize: 13)),
          if (a.note != null) Text('“${a.note}”', style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic)),
          const SizedBox(height: 6),
          Text(a.partnerStatusText, key: Key('request-status-${a.id}'),
              style: TextStyle(fontSize: 13, color: a.status == AddonStatus.accepted ? Palette.ok : Palette.gold)),
          if (a.status.isOpen) const SizedBox(height: 8),
          if (a.status == AddonStatus.requested)
            Wrap(spacing: 8, children: [
              FilledButton(key: Key('accept-${a.id}'), style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                  onPressed: busy ? null : () => _run(a.id, () => _api.respondAddon(a.id, true), 'Accepted. It is booked.'),
                  child: const Text('Accept')),
              OutlinedButton(key: Key('decline-${a.id}'), style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
                  onPressed: busy ? null : () => _decline(a), child: const Text('Decline')),
            ]),
          if (a.status == AddonStatus.accepted)
            Wrap(spacing: 8, children: [
              if (a.canComplete)
                FilledButton(key: Key('done-${a.id}'), style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                    onPressed: busy ? null : () => _run(a.id, () => _api.completeAddon(a.id), 'Marked done.'),
                    child: const Text('Mark done')),
              if (!a.canComplete)
                OutlinedButton(key: Key('withdraw-${a.id}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
                    onPressed: busy ? null : () => _withdraw(a), child: const Text('Withdraw')),
            ]),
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
    Widget section(String title, List<RideAddon> list, String empty) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(padding: const EdgeInsets.only(top: 16, bottom: 8), child: Eyebrow(title)),
            if (list.isEmpty) Text(empty, style: const TextStyle(color: Palette.muted)),
            for (final a in list) _card(a),
          ],
        );
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        if (_notice != null)
          Padding(padding: const EdgeInsets.only(top: 8),
              child: Text(_notice!, key: const Key('requests-notice'), style: const TextStyle(color: Palette.gold))),
        if (d.missing.isNotEmpty) _MissingNote(d.missing),
        section('New requests', d.waiting, 'No new requests.'),
        section('Booked', d.booked, 'Nothing booked.'),
        if (d.past.isNotEmpty) section('Last 30 days', d.past, ''),
        const SizedBox(height: 12),
        const StandInNote('Nothing is charged yet: the customer\'s price is recorded and paid out later.'),
      ]),
    );
  }
}

class _MissingNote extends StatelessWidget {
  const _MissingNote(this.missing);
  final List<String> missing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text('Customers do not see your offers until these are approved: ${missing.join(', ')}. '
            'Upload them in Documents.', key: const Key('services-missing'), style: const TextStyle(color: Palette.danger)),
      );
}

/// A service partner's offers: add one, change one, switch one off.
class OffersTab extends StatefulWidget {
  const OffersTab({super.key});
  @override
  State<OffersTab> createState() => _OffersTabState();
}

class _OffersTabState extends State<OffersTab> {
  ServiceDesk? _desk;
  Object? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_desk == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final d = await ApiScope.of(context).myServiceDesk();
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

  Future<void> _edit([ServiceOffer? o]) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => OfferFormScreen(offer: o)));
    if (saved == true) await _load();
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
        if (d.missing.isNotEmpty) _MissingNote(d.missing),
        if (d.offers.isEmpty)
          const Padding(padding: EdgeInsets.only(top: 8),
              child: Text('No offers yet. Customers add your offers to rides they have booked.',
                  style: TextStyle(color: Palette.muted))),
        for (final o in d.offers)
          Card(
            key: Key('offer-${o.id}'),
            child: ListTile(
              title: Text(o.title),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${o.category.label} · ${o.summary}'),
                Text(o.standing, key: Key('offer-standing-${o.id}'),
                    style: TextStyle(color: o.live ? Palette.ok : Palette.gold, fontSize: 12)),
              ]),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _edit(o),
            ),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(key: const Key('add-offer'), onPressed: _edit, icon: const Icon(Icons.add),
            label: const Text('Add an offer')),
        const SizedBox(height: 8),
        const Text('A change applies to requests made afterwards; what customers already asked for keeps its price.',
            style: TextStyle(color: Palette.muted, fontSize: 12)),
      ]),
    );
  }
}

/// Add an offer, or change one.
class OfferFormScreen extends StatefulWidget {
  const OfferFormScreen({super.key, this.offer});
  final ServiceOffer? offer;
  @override
  State<OfferFormScreen> createState() => _OfferFormScreenState();
}

class _OfferFormScreenState extends State<OfferFormScreen> {
  late final OfferDraft _d = widget.offer == null ? OfferDraft() : OfferDraft.of(widget.offer!);
  late final _title = TextEditingController(text: _d.title);
  late final _description = TextEditingController(text: _d.description);
  late final _price = TextEditingController(text: _d.price);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_title, _description, _price]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    _d
      ..title = _title.text
      ..description = _description.text
      ..price = _price.text;
    final problem = offerProblem(_d);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ApiScope.of(context).saveOffer(_d);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.offer == null ? 'Add an offer' : 'Change the offer')),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
          DropdownButtonFormField<ServiceCategory>(
            key: const Key('offer-category'),
            initialValue: _d.category,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Kind of service'),
            items: [for (final c in ServiceCategory.values) DropdownMenuItem(value: c, child: Text(c.label))],
            onChanged: (c) => setState(() => _d.category = c),
          ),
          if (_d.category == ServiceCategory.chef)
            const Padding(padding: EdgeInsets.only(top: 4),
                child: Text('Chef offers need your food handler certificate approved (Documents).',
                    style: TextStyle(color: Palette.muted, fontSize: 12))),
          TextField(key: const Key('offer-title'), controller: _title, maxLength: 80,
              decoration: const InputDecoration(labelText: 'Title customers see')),
          TextField(key: const Key('offer-description'), controller: _description, maxLength: 500, maxLines: 3,
              decoration: const InputDecoration(labelText: 'What is included')),
          TextField(key: const Key('offer-price'), controller: _price,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Price before tax (CA\$)')),
          DropdownButtonFormField<int>(
            key: const Key('offer-duration'),
            initialValue: offerDurations.contains(_d.durationMinutes) ? _d.durationMinutes : null,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'How long it takes'),
            items: [for (final m in offerDurations) DropdownMenuItem(value: m, child: Text(durationText(m)))],
            onChanged: (m) => setState(() => _d.durationMinutes = m ?? _d.durationMinutes),
          ),
          DropdownButtonFormField<int>(
            key: const Key('offer-notice'),
            initialValue: offerNotices.contains(_d.minNoticeHours) ? _d.minNoticeHours : null,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Notice you need'),
            items: [for (final h in offerNotices) DropdownMenuItem(value: h, child: Text(noticeText(h)))],
            onChanged: (h) => setState(() => _d.minNoticeHours = h ?? _d.minNoticeHours),
          ),
          const SizedBox(height: 12),
          RadioGroup<AddonPlace>(
            groupValue: _d.place,
            onChanged: (p) => setState(() => _d.place = p),
            child: Column(children: [
              for (final p in AddonPlace.values)
                RadioListTile<AddonPlace>(key: Key('place-${p.db}'), value: p, title: Text(p.label), subtitle: Text(p.line)),
            ]),
          ),
          SwitchListTile(
            key: const Key('offer-active'),
            value: _d.active,
            onChanged: (v) => setState(() => _d.active = v),
            title: const Text('Shown to customers'),
          ),
          if (widget.offer?.hiddenByDesk ?? false)
            Text('Hidden by the desk: ${widget.offer!.hiddenNote ?? ''}', style: const TextStyle(color: Palette.danger)),
          if (_error != null)
            Padding(padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, key: const Key('offer-error'), style: const TextStyle(color: Palette.danger))),
          const SizedBox(height: 20),
          FilledButton(key: const Key('save-offer'), onPressed: _busy ? null : _save,
              child: Text(_busy ? 'Saving…' : 'Save')),
        ]),
      );
}
