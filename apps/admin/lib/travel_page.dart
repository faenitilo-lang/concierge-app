import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'partners_page.dart';

/// Travel: hotel and flight requests the desk prices with suppliers and books by hand, the stays and charters hosts
/// have been asked for (which the desk can cancel with a reason), and every host's places, which the desk can hide
/// from guests or show again. Hosts themselves are approved on the Partners page. The database checks every move.
class TravelPage extends StatefulWidget {
  const TravelPage({super.key});
  @override
  State<TravelPage> createState() => _TravelPageState();
}

class _TravelPageState extends State<TravelPage> {
  bool _openTravel = true, _openStays = true;

  Widget _toggle(String key, bool value, void Function(bool) set) => SegmentedButton<bool>(
        segments: [
          ButtonSegment(value: true, label: Text('Open', key: Key('$key-open'))),
          ButtonSegment(value: false, label: Text('All', key: Key('$key-all'))),
        ],
        selected: {value},
        onSelectionChanged: (s) => setState(() => set(s.first)),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Travel')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(children: [
              const Expanded(child: Eyebrow('Hotels and flights')),
              _toggle('travel', _openTravel, (v) => _openTravel = v),
            ]),
            const SizedBox(height: 8),
            const StandInNote('Booked by hand with the supplier: nothing is charged in the app. Selling travel in '
                'Ontario needs TICO registration first.'),
            const SizedBox(height: 8),
            Loader<List<TravelRequest>>(
              key: ValueKey('travel-$_openTravel'),
              load: (api) => api.adminTravel(openOnly: _openTravel),
              builder: (context, list, reload) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (list.isEmpty)
                    Text(_openTravel ? 'No requests are waiting.' : 'No requests yet.', key: const Key('no-travel')),
                  for (final r in list) TravelCard(request: r, reload: reload),
                ],
              ),
            ),
            const SizedBox(height: 28),
            Row(children: [
              const Expanded(child: Eyebrow('Stays and charters')),
              _toggle('stays', _openStays, (v) => _openStays = v),
            ]),
            const SizedBox(height: 8),
            Loader<List<StayBooking>>(
              key: ValueKey('stays-$_openStays'),
              load: (api) => api.adminStays(openOnly: _openStays),
              builder: (context, list, reload) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (list.isEmpty)
                    Text(_openStays ? 'No stays are waiting or booked.' : 'No stays yet.', key: const Key('no-stays')),
                  for (final b in list) DeskStayCard(booking: b, reload: reload),
                ],
              ),
            ),
            const SizedBox(height: 28),
            const Eyebrow('Places'),
            Loader<List<Listing>>(
              load: (api) => api.adminListings(),
              builder: (context, list, reload) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (list.isEmpty) const Text('No host has listed a place yet.', key: Key('no-listings')),
                  for (final l in list) ListingCard(listing: l, reload: reload),
                ],
              ),
            ),
          ],
        ),
      );
}

ButtonStyle get _outlined => OutlinedButton.styleFrom(minimumSize: const Size(96, 40));
ButtonStyle get _filled => FilledButton.styleFrom(minimumSize: const Size(96, 40));

class TravelCard extends StatelessWidget {
  const TravelCard({super.key, required this.request, required this.reload});
  final TravelRequest request;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final r = request;
    final api = ApiScope.of(context);
    final who = [r.customerName, r.customerEmail].whereType<String>().join(' · ');
    final waiting = r.status == TravelStatus.requested || r.status == TravelStatus.quoted;
    return Card(
      key: Key('travel-${r.id}'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${r.kind.label}: ${r.title}', style: const TextStyle(fontWeight: FontWeight.w600)),
          Text('${r.dates} · ${r.party}${r.budget == null ? '' : ' · budget ${formatCad(r.budget)}'}'),
          Text('For ${who.isEmpty ? 'a customer' : who}'),
          if (r.notes.isNotEmpty) Text('Notes: ${r.notes}'),
          Text(switch (r.status) {
            TravelStatus.requested => 'New: no option sent yet',
            TravelStatus.quoted => 'Quoted: waiting for the customer',
            TravelStatus.accepted => 'To book: ${r.accepted?.supplier ?? 'the accepted option'}'
                '${r.accepted == null ? '' : ' · ${formatCad(r.accepted!.total)}'}',
            _ => r.statusText,
          }, key: Key('travel-status-${r.id}'),
              style: const TextStyle(color: Palette.muted)),
          for (final q in r.quotes)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(key: Key('desk-quote-${q.id}'), children: [
                Expanded(
                  child: Text('${q.supplier} · ${formatCad(q.total)} · '
                      '${q.status == 'open' ? 'open until ${TorontoTime.format(q.validUntil)}' : q.status}'),
                ),
                if (q.status == 'open')
                  TextButton(
                    key: Key('withdraw-${q.id}'),
                    onPressed: () => runAction(context, () async {
                      await api.adminWithdrawTravelQuote(q.id);
                      await reload();
                    }, done: 'Withdrawn. The customer no longer sees it.'),
                    child: const Text('Withdraw'),
                  ),
              ]),
            ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (waiting)
              FilledButton(
                key: Key('quote-travel-${r.id}'),
                style: _filled,
                onPressed: () async {
                  final sent = await Navigator.of(context)
                      .push<bool>(MaterialPageRoute(builder: (_) => TravelQuoteComposer(request: r)));
                  if (sent == true && context.mounted) {
                    await runAction(context, reload, done: 'Sent. The customer sees it in the app.');
                  }
                },
                child: const Text('Send an option'),
              ),
            if (waiting)
              OutlinedButton(
                key: Key('close-travel-${r.id}'),
                style: _outlined,
                onPressed: () async {
                  final why = await askWhy(context, 'Close ${r.title}', 'Close',
                      label: 'Why nothing can be offered (the customer sees this)');
                  if (why == null || !context.mounted) return;
                  await runAction(context, () async {
                    await api.adminCloseTravel(r.id, why);
                    await reload();
                  }, done: 'Closed. The customer sees why.');
                },
                child: const Text('Close'),
              ),
            if (r.status == TravelStatus.accepted)
              FilledButton(
                key: Key('booked-travel-${r.id}'),
                style: _filled,
                onPressed: () async {
                  final ref = await askWhy(context, 'Booked with ${r.accepted?.supplier ?? 'the supplier'}', 'Save',
                      label: 'The supplier\'s booking reference (the customer sees it)');
                  if (ref == null || !context.mounted) return;
                  await runAction(context, () async {
                    await api.adminMarkTravelBooked(r.id, ref);
                    await reload();
                  }, done: 'Marked booked. The customer sees the reference.');
                },
                child: const Text('Mark booked'),
              ),
            if (r.status.isOpen || r.status == TravelStatus.booked)
              OutlinedButton(
                key: Key('cancel-travel-${r.id}'),
                style: _outlined,
                onPressed: () async {
                  final why = await askWhy(context, 'Cancel ${r.title}', 'Cancel it',
                      label: 'Why (the customer sees this)');
                  if (why == null || !context.mounted) return;
                  await runAction(context, () async {
                    await api.cancelTravel(r.id, reason: why);
                    await reload();
                  }, done: 'Cancelled. The customer sees why.');
                },
                child: const Text('Cancel'),
              ),
          ]),
        ]),
      ),
    );
  }
}

/// An option from a supplier: its lines with their taxes included, how long it holds, and its terms.
class TravelQuoteComposer extends StatefulWidget {
  const TravelQuoteComposer({super.key, required this.request});
  final TravelRequest request;
  @override
  State<TravelQuoteComposer> createState() => _TravelQuoteComposerState();
}

class _TravelQuoteComposerState extends State<TravelQuoteComposer> {
  final _supplier = TextEditingController();
  final _labels = <TextEditingController>[TextEditingController()];
  final _amounts = <TextEditingController>[TextEditingController()];
  final _days = TextEditingController(text: '3');
  final _terms = TextEditingController();
  String? _problem;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_supplier, ..._labels, ..._amounts, _days, _terms]) {
      c.dispose();
    }
    super.dispose();
  }

  List<QuoteLineDraft> get _lines => [
        for (var i = 0; i < _labels.length; i++) QuoteLineDraft(_labels[i].text, parseMinor(_amounts[i].text)),
      ];

  Future<void> _send() async {
    if (_busy) return;
    final lines = _lines, days = int.tryParse(_days.text.trim());
    final problem =
        travelQuoteProblem(supplier: _supplier.text, lines: lines, validDays: days, terms: _terms.text);
    if (problem != null) return setState(() => _problem = problem);
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await ApiScope.of(context).adminQuoteTravel(widget.request.id,
          travelQuoteJson(supplier: _supplier.text, lines: lines, validDays: days!, terms: _terms.text));
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    final lines = _lines;
    final total = lines.every((l) => l.amount != null) ? lines.fold<int>(0, (s, l) => s + l.amount!) : null;
    return Scaffold(
      appBar: AppBar(title: Text('Option: ${r.title}')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(padding: const EdgeInsets.all(24), children: [
            Text('${r.dates} · ${r.party}${r.budget == null ? '' : ' · budget ${formatCad(r.budget)}'}',
                style: const TextStyle(color: Palette.muted)),
            if (r.notes.isNotEmpty) Text(r.notes),
            const SizedBox(height: 16),
            TextField(key: const Key('tq-supplier'), controller: _supplier, maxLength: 120,
                decoration: const InputDecoration(labelText: 'Supplier (the hotel or the airline)')),
            const Eyebrow('Lines, taxes included'),
            for (var i = 0; i < _labels.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  Expanded(
                    flex: 3,
                    child: TextField(key: Key('tq-label-$i'), controller: _labels[i], maxLength: 120,
                        decoration: const InputDecoration(labelText: 'Description', counterText: ''),
                        onChanged: (_) => setState(() {})),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(key: Key('tq-amount-$i'), controller: _amounts[i],
                        decoration: const InputDecoration(labelText: 'Amount (CA\$)'), onChanged: (_) => setState(() {})),
                  ),
                ]),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('tq-add-line'),
                onPressed: _labels.length < 12
                    ? () => setState(() {
                          _labels.add(TextEditingController());
                          _amounts.add(TextEditingController());
                        })
                    : null,
                icon: const Icon(Icons.add),
                label: const Text('Add a line'),
              ),
            ),
            if (total != null && total > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text('Total ${formatCad(total)}', key: const Key('tq-total'),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            TextField(key: const Key('tq-days'), controller: _days,
                decoration: const InputDecoration(labelText: 'Valid for (days, 1 to 14)')),
            TextField(key: const Key('tq-terms'), controller: _terms, maxLength: 1000, maxLines: 3,
                decoration: const InputDecoration(labelText: 'The supplier\'s terms: what can be changed or refunded')),
            if (_problem != null)
              Padding(padding: const EdgeInsets.only(top: 12),
                  child: Text(_problem!, key: const Key('tq-problem'), style: const TextStyle(color: Palette.danger))),
            const SizedBox(height: 16),
            FilledButton(key: const Key('tq-send'), onPressed: _busy ? null : _send,
                child: Text(_busy ? 'Sending…' : 'Send to the customer')),
          ]),
        ),
      ),
    );
  }
}

class DeskStayCard extends StatelessWidget {
  const DeskStayCard({super.key, required this.booking, required this.reload});
  final StayBooking booking;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final b = booking;
    final guest = [b.guestName, b.guestEmail].whereType<String>().join(' · ');
    final host = [b.hostName, b.hostEmail].whereType<String>().join(' · ');
    return Card(
      key: Key('desk-stay-${b.id}'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${b.title} · ${formatCad(b.total)}', style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('${b.when} · ${b.guestsText} · ${b.area}'),
              Text('For ${guest.isEmpty ? 'a guest' : guest} · host ${host.isEmpty ? 'a host' : host}'),
              if (b.note != null) Text('Note: ${b.note}'),
              Text(
                [
                  b.statusText,
                  if (b.status == StayStatus.requested) 'answer due ${TorontoTime.format(b.respondBy)}',
                ].join(' · '),
                key: Key('desk-stay-status-${b.id}'),
                style: const TextStyle(color: Palette.muted),
              ),
            ]),
          ),
          if (b.status.isOpen)
            OutlinedButton(
              key: Key('cancel-stay-${b.id}'),
              style: _outlined,
              onPressed: () async {
                final why = await askWhy(context, 'Cancel ${b.title}', 'Cancel it',
                    label: 'Why (the guest and the host see this)');
                if (why == null || !context.mounted) return;
                await runAction(context, () async {
                  await ApiScope.of(context).cancelStay(b.id, 0, reason: why);
                  await reload();
                }, done: 'Cancelled, with no fee. The guest and the host see why.');
              },
              child: const Text('Cancel'),
            ),
        ]),
      ),
    );
  }
}

class ListingCard extends StatelessWidget {
  const ListingCard({super.key, required this.listing, required this.reload});
  final Listing listing;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final l = listing;
    final api = ApiScope.of(context);
    final who = [l.hostName, l.hostEmail].whereType<String>().join(' · ');
    return Card(
      key: Key('listing-${l.id}'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${l.title} · ${who.isEmpty ? 'a host' : who}', style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('${l.kind.label} · ${l.area} · ${l.priceText} · ${l.summary}'),
              if (l.address != null) Text(l.address!, style: const TextStyle(color: Palette.muted)),
              Text(
                [
                  l.standing,
                  if (l.openBookings > 0) '${l.openBookings} open ${l.openBookings == 1 ? 'booking' : 'bookings'}',
                ].join(' · '),
                key: Key('listing-standing-${l.id}'),
                style: TextStyle(color: l.live ? Palette.ok : Palette.muted),
              ),
            ]),
          ),
          if (!l.hiddenByDesk)
            OutlinedButton(
              key: Key('hide-listing-${l.id}'),
              style: _outlined,
              onPressed: () async {
                final why = await askWhy(context, 'Hide ${l.title} from guests', 'Hide',
                    label: 'Why (the host sees this)');
                if (why == null || !context.mounted) return;
                await runAction(context, () async {
                  await api.adminHideListing(l.id, true, note: why);
                  await reload();
                }, done: 'Hidden. Bookings already made stand.');
              },
              child: const Text('Hide'),
            )
          else
            FilledButton(
              key: Key('show-listing-${l.id}'),
              style: _filled,
              onPressed: () => runAction(context, () async {
                await api.adminHideListing(l.id, false);
                await reload();
              }, done: 'Shown to guests again.'),
              child: const Text('Show again'),
            ),
        ]),
      ),
    );
  }
}
