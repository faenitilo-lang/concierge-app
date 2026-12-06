import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// One bespoke journey: what was asked, the desk's quotes (accept one), and cancelling with the fee shown first.
class JourneyScreen extends StatefulWidget {
  const JourneyScreen({super.key, required this.journeyId});
  final String journeyId;
  @override
  State<JourneyScreen> createState() => _JourneyScreenState();
}

class _JourneyScreenState extends State<JourneyScreen> {
  Journey? _journey;
  Object? _loadError;
  String? _notice;
  bool _busy = false;

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_journey == null && _loadError == null) _load();
  }

  Future<void> _load() async {
    try {
      final all = await _api.myJourneys();
      final j = [
        for (final x in all)
          if (x.id == widget.journeyId) x,
      ].firstOrNull;
      if (!mounted) return;
      setState(() {
        _journey = j;
        _loadError = j == null ? const ApiException('This journey was not found.') : null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _accept(JourneyQuote q) async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Accept ${formatCad(q.total)}?'),
        content: Text(
          '${q.cancelTerms}\n\nPayment is not connected yet: accepting books the journey at this price and '
          'nothing is charged.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not yet')),
          FilledButton(
            key: const Key('confirm-accept'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Accept'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() => _api.acceptJourneyQuote(q.id, q.total), done: 'Booked. The desk will confirm your chauffeurs.');
  }

  Future<void> _cancel() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final terms = await _api.journeyCancelTerms(widget.journeyId);
      if (!mounted) return;
      if (!terms.canCancel) return setState(() => _notice = terms.message);
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Cancel this journey?'),
          content: Text(terms.message, key: const Key('j-cancel-message')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
            FilledButton(
              key: const Key('j-confirm-cancel'),
              onPressed: () => Navigator.pop(c, true),
              child: Text(terms.fee == 0 ? 'Cancel' : 'Cancel and pay ${formatCad(terms.fee)}'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      await _api.cancelJourney(widget.journeyId, terms.fee);
      if (mounted) setState(() => _notice = 'Cancelled.');
    } on ApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
      await _load();
    }
  }

  Future<void> _run(Future<void> Function() call, {required String done}) async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await call();
      if (mounted) setState(() => _notice = done);
    } on ApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
      await _load();
    }
  }

  /// The database shows the customer only the chauffeurs who accepted: a name and a car each.
  List<Widget> _chauffeurs(Journey j) {
    final drivers = [for (final d in j.chauffeurs) if (d.status == CrewStatus.accepted) d];
    final waiting = j.vehicles - drivers.length;
    return [
      const SizedBox(height: 18),
      Eyebrow(j.vehicles == 1 ? 'Your chauffeur' : 'Your chauffeurs'),
      for (final d in drivers)
        ListTile(
          key: Key('j-driver-${d.id ?? d.name}'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.person_outline),
          title: Text(d.name),
          subtitle: d.car == null ? null : Text(d.car!),
        ),
      if (j.status == JourneyStatus.booked && waiting > 0)
        Text(
          drivers.isEmpty
              ? 'The desk is choosing your ${j.vehicles == 1 ? 'chauffeur' : 'chauffeurs'}. '
                    'Names and cars appear here once they accept.'
              : 'The desk is choosing the chauffeur for ${waiting == 1 ? 'the other car' : 'the other $waiting cars'}.',
          key: const Key('j-drivers-waiting'),
          style: const TextStyle(color: Palette.muted),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final j = _journey;
    if (j == null) {
      return Scaffold(
        appBar: AppBar(),
        body: _loadError != null
            ? ErrorPanel(_loadError!, onRetry: _load)
            : const Center(child: CircularProgressIndicator()),
      );
    }
    final accepted = j.accepted;
    final open = [
      for (final q in j.quotes)
        if (q.id != j.acceptedQuoteId) q,
    ];
    return Scaffold(
      appBar: AppBar(title: Text(j.occasion.label)),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Text(j.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
              TorontoTime.format(j.startsAt) + (j.endsAt == null ? '' : '  →  ${TorontoTime.format(j.endsAt!)}'),
              style: const TextStyle(color: Palette.muted),
            ),
            const SizedBox(height: 4),
            Text(
              '${j.passengers} passengers · ${j.bags} bags · ${j.vehicles} ${j.vehicles == 1 ? 'car' : 'cars'}'
              '${j.category == null ? '' : ' · ${j.category!.label}'}${j.accountName == null ? '' : ' · billed to ${j.accountName}'}',
              style: const TextStyle(color: Palette.muted),
            ),
            const SizedBox(height: 10),
            Text(j.notes),
            const SizedBox(height: 16),
            Text(
              switch (j.status) {
                JourneyStatus.requested => 'The desk is preparing your quote. It will appear here.',
                JourneyStatus.quoted => 'Your quote is ready. Accept it to book.',
                JourneyStatus.booked => 'Booked.',
                JourneyStatus.completed => 'Completed. Thank you for travelling with CONCIERGE.',
                JourneyStatus.cancelled =>
                  (j.cancellationCharged ?? 0) == 0
                      ? 'Cancelled at no charge.'
                      : 'Cancelled. Cancellation fee: ${formatCad(j.cancellationCharged!)}.',
                JourneyStatus.closed => 'The desk could not arrange this journey: ${j.closedNote ?? ''}',
              },
              key: const Key('j-status'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (_notice != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  _notice!,
                  key: const Key('j-notice'),
                  style: const TextStyle(color: Palette.gold),
                ),
              ),
            if (accepted != null) ...[
              const SizedBox(height: 18),
              const Eyebrow('Your booking'),
              _QuoteCard(quote: accepted),
            ],
            if (j.status == JourneyStatus.booked || j.status == JourneyStatus.completed) ..._chauffeurs(j),
            if (open.isNotEmpty && j.status == JourneyStatus.quoted) ...[
              const SizedBox(height: 18),
              Eyebrow(open.length == 1 ? 'Quote' : 'Quotes'),
              for (final q in open) _QuoteCard(quote: q, onAccept: q.canAccept && !_busy ? () => _accept(q) : null),
            ],
            if (j.status.isOpen) ...[
              const SizedBox(height: 20),
              OutlinedButton(
                key: const Key('j-cancel'),
                onPressed: _busy ? null : _cancel,
                child: Text(j.status == JourneyStatus.booked ? 'Cancel the journey' : 'Withdraw the request'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _QuoteCard extends StatelessWidget {
  const _QuoteCard({required this.quote, this.onAccept});
  final JourneyQuote quote;
  final VoidCallback? onAccept;
  @override
  Widget build(BuildContext context) {
    final expired = quote.status == 'expired';
    return Card(
      key: Key('quote-${quote.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(quote.category.label, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            PriceLines(lines: quote.lines, total: quote.total),
            if (quote.note != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(quote.note!)),
            const SizedBox(height: 8),
            Text(quote.cancelTerms, style: const TextStyle(fontSize: 13)),
            if (quote.status == 'open' || expired)
              Text(
                expired
                    ? 'This quote has expired. Ask the desk for a new one.'
                    : 'Valid until ${TorontoTime.format(quote.validUntil)}',
                style: TextStyle(fontSize: 12, color: expired ? Palette.danger : Palette.muted),
              ),
            if (quote.status == 'open') ...[
              const SizedBox(height: 12),
              FilledButton(
                key: Key('accept-${quote.id}'),
                onPressed: onAccept,
                child: Text('Accept · ${formatCad(quote.total)}'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
