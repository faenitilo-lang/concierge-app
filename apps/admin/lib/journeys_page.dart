import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'choose_journey_chauffeur.dart';
import 'partners_page.dart';

/// HST as the database adds it today. The form only previews it: the database adds the real tax line when the quote
/// is sent.
const quoteTaxBps = 1300;

/// Bespoke journey requests: who asked, what for, the quotes sent, and the desk's moves (quote, withdraw a quote,
/// close with a reason, mark completed). The database checks every move again.
class JourneysPage extends StatefulWidget {
  const JourneysPage({super.key, this.now});
  final DateTime Function()? now;
  @override
  State<JourneysPage> createState() => _JourneysPageState();
}

class _JourneysPageState extends State<JourneysPage> {
  bool _openOnly = true;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Bespoke journeys'),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 16),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Open', key: Key('journeys-open'))),
              ButtonSegment(value: false, label: Text('All', key: Key('journeys-all'))),
            ],
            selected: {_openOnly},
            onSelectionChanged: (s) => setState(() => _openOnly = s.first),
          ),
        ),
      ],
    ),
    body: Loader<List<Journey>>(
      key: ValueKey(_openOnly),
      load: (api) => api.adminJourneys(openOnly: _openOnly),
      builder: (context, list, reload) => RefreshIndicator(
        onRefresh: reload,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (list.isEmpty) Text(_openOnly ? 'No requests waiting.' : 'No journeys yet.'),
            for (final j in list) JourneyCard(journey: j, reload: reload, now: (widget.now ?? DateTime.now)()),
          ],
        ),
      ),
    ),
  );
}

String quoteStatusLabel(String status) => switch (status) {
  'open' => 'Sent, waiting for the customer',
  'expired' => 'Expired',
  'accepted' => 'Accepted',
  'withdrawn' => 'Withdrawn',
  'superseded' => 'Not chosen',
  _ => status,
};

class JourneyCard extends StatelessWidget {
  const JourneyCard({super.key, required this.journey, required this.reload, required this.now});
  final Journey journey;
  final Future<void> Function() reload;
  final DateTime now;

  Future<void> _quote(BuildContext context) async {
    final sent = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => QuoteComposer(journey: journey), fullscreenDialog: true));
    if (sent == true) await reload();
  }

  Future<void> _close(BuildContext context) async {
    final note = await askWhy(
      context,
      'Close this request',
      'Close',
      label: 'Why the desk cannot arrange it (the customer sees this)',
    );
    if (note == null || !context.mounted) return;
    await runAction(context, () async {
      await ApiScope.of(context).adminCloseJourney(journey.id, note);
      await reload();
    }, done: 'Closed. The customer sees why.');
  }

  Future<void> _choose(BuildContext context) async {
    final m = ScaffoldMessenger.of(context);
    final done = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => ChooseJourneyChauffeurScreen(journey: journey)));
    if (done == null) return;
    await reload();
    m
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(done, key: const Key('journey-offered'))));
  }

  Future<void> _takeBack(BuildContext context, JourneyDriver d) async {
    final note = await askWhy(
      context,
      'Take the journey back from ${d.name}',
      'Take back',
      label: 'Why (the chauffeur sees this)',
    );
    if (note == null || !context.mounted) return;
    if (note.trim().isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Say why, for the chauffeur.', key: Key('action-error'))));
      return;
    }
    await runAction(context, () async {
      await ApiScope.of(context).withdrawJourneyDriver(d.id!, note.trim());
      await reload();
    }, done: 'Taken back. ${d.name} is told why.');
  }

  /// Who drives it: every chauffeur asked, with where each stands; the desk gives cars out until each has one.
  List<Widget> _crew(BuildContext context, bool started) {
    final j = journey;
    final open = j.status == JourneyStatus.booked && !started;
    return [
      const Divider(height: 24),
      Text(
        'Chauffeurs · ${j.vehicles - j.carsOpen} of ${j.vehicles} ${j.vehicles == 1 ? 'car' : 'cars'} given',
        key: Key('crew-count-${j.id}'),
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      if (j.chauffeurs.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Text('Nobody asked yet.', style: TextStyle(color: Palette.muted)),
        ),
      for (final d in j.chauffeurs)
        Padding(
          key: Key('crew-${d.id}'),
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  [
                    d.name,
                    if (d.car != null) d.car!,
                    d.status.label + (d.declineReason == null ? '' : ': ${d.declineReason}'),
                  ].join(' · '),
                  key: Key('crew-text-${d.id}'),
                ),
              ),
              if (open && d.status.taken && d.id != null)
                TextButton(
                  key: Key('take-back-${d.id}'),
                  onPressed: () => _takeBack(context, d),
                  child: const Text('Take back'),
                ),
            ],
          ),
        ),
      if (open) ...[
        const SizedBox(height: 8),
        if (j.carsOpen > 0)
          OutlinedButton(
            key: Key('choose-crew-${j.id}'),
            onPressed: () => _choose(context),
            child: const Text('Choose a chauffeur'),
          )
        else
          const Text(
            'Every car has a chauffeur. Take one back to give it to someone else.',
            style: TextStyle(color: Palette.muted),
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final j = journey;
    final api = ApiScope.of(context);
    final waiting = j.status == JourneyStatus.requested || j.status == JourneyStatus.quoted;
    final liveQuotes = [
      for (final q in j.quotes)
        if (q.status == 'open') q,
    ].length;
    final started = !j.startsAt.isAfter(now);
    return Card(
      key: Key('journey-${j.id}'),
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${j.occasion.label} · ${j.title}',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                  ),
                ),
                Text(
                  j.status.label,
                  key: Key('journey-status-${j.id}'),
                  style: const TextStyle(color: Palette.muted),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(TorontoTime.format(j.startsAt) + (j.endsAt == null ? '' : '  →  ${TorontoTime.format(j.endsAt!)}')),
            Text(
              '${j.passengers} passengers · ${j.bags} bags · ${j.vehicles} ${j.vehicles == 1 ? 'car' : 'cars'}'
              '${j.category == null ? ' · class: desk to suggest' : ' · ${j.category!.label}'}',
              style: const TextStyle(color: Palette.muted),
            ),
            Text(
              [
                j.bookedBy,
                j.customerEmail,
                if (j.accountName != null) 'billed to ${j.accountName}',
              ].whereType<String>().join(' · '),
              key: Key('journey-customer-${j.id}'),
            ),
            if (j.dropoff != null)
              Text('To ${j.dropoff!.label}, ${j.dropoff!.address}', style: const TextStyle(color: Palette.muted)),
            const SizedBox(height: 8),
            Text(j.notes),
            if (j.closedNote != null)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text('Closed: ${j.closedNote}')),
            if (j.cancellationCharged != null)
              Text('Cancelled by the customer · fee ${formatCad(j.cancellationCharged!)}'),
            if (j.quotes.isNotEmpty) ...[
              const Divider(height: 24),
              for (final q in j.quotes)
                Padding(
                  key: Key('desk-quote-${q.id}'),
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '${q.category.label} · ${quoteStatusLabel(q.status)}',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            PriceLines(lines: q.lines, total: q.total),
                            Text(
                              '${q.cancelTerms} Valid until ${TorontoTime.format(q.validUntil)}.',
                              style: const TextStyle(fontSize: 12, color: Palette.muted),
                            ),
                          ],
                        ),
                      ),
                      if (q.status == 'open')
                        TextButton(
                          key: Key('withdraw-${q.id}'),
                          onPressed: () => runAction(context, () async {
                            await api.adminWithdrawQuote(q.id);
                            await reload();
                          }, done: 'Withdrawn.'),
                          child: const Text('Withdraw'),
                        ),
                    ],
                  ),
                ),
            ],
            if (j.status == JourneyStatus.booked || j.chauffeurs.isNotEmpty) ..._crew(context, started),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (waiting) ...[
                  FilledButton(
                    key: Key('quote-${j.id}'),
                    style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                    // The database allows three live quotes at once; the button says so before it is pressed.
                    onPressed: liveQuotes < 3 ? () => _quote(context) : null,
                    child: Text(j.quotes.isEmpty ? 'Send a quote' : 'Send another quote'),
                  ),
                  if (liveQuotes >= 3) const Text('Withdraw a quote before sending a fourth.'),
                  OutlinedButton(
                    key: Key('close-${j.id}'),
                    onPressed: () => _close(context),
                    child: const Text('Close'),
                  ),
                ],
                if (j.status == JourneyStatus.booked) ...[
                  FilledButton(
                    key: Key('complete-${j.id}'),
                    style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                    onPressed: started
                        ? () => runAction(context, () async {
                            await api.adminCompleteJourney(j.id);
                            await reload();
                          }, done: 'Completed.')
                        : null,
                    child: const Text('Mark completed'),
                  ),
                  if (!started) const Text('Can be completed once it has started.'),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The desk writes the lines (before tax); the total with HST is shown as it will be sent.
class QuoteComposer extends StatefulWidget {
  const QuoteComposer({super.key, required this.journey});
  final Journey journey;
  @override
  State<QuoteComposer> createState() => _QuoteComposerState();
}

class _QuoteComposerState extends State<QuoteComposer> {
  late Category? _category = widget.journey.category;
  final _labels = <TextEditingController>[];
  final _amounts = <TextEditingController>[];
  final _days = TextEditingController(text: '7');
  final _fee = TextEditingController(text: '0.00');
  final _hours = TextEditingController(text: '72');
  final _note = TextEditingController();
  String? _problem;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _addLine();
  }

  @override
  void dispose() {
    for (final c in [..._labels, ..._amounts, _days, _fee, _hours, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  void _addLine() {
    _labels.add(TextEditingController());
    _amounts.add(TextEditingController());
  }

  List<QuoteLineDraft> get _lines => [
    for (var i = 0; i < _labels.length; i++) QuoteLineDraft(_labels[i].text, parseMinor(_amounts[i].text)),
  ];

  Future<void> _send() async {
    if (_busy) return;
    final lines = _lines,
        days = int.tryParse(_days.text.trim()),
        fee = parseMinor(_fee.text),
        hours = int.tryParse(_hours.text.trim());
    final problem = deskQuoteProblem(
      category: _category,
      lines: lines,
      validDays: days,
      cancelFee: fee,
      freeCancelHours: hours,
      taxBps: quoteTaxBps,
    );
    if (problem != null) return setState(() => _problem = problem);
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await ApiScope.of(context).adminQuoteJourney(
        widget.journey.id,
        deskQuoteJson(
          category: _category!,
          lines: lines,
          validDays: days!,
          cancelFee: fee!,
          freeCancelHours: hours!,
          note: _note.text,
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final j = widget.journey;
    final lines = _lines;
    final ok = lines.every((l) => l.amount != null);
    final sub = ok ? lines.fold<int>(0, (s, l) => s + l.amount!) : null;
    return Scaffold(
      appBar: AppBar(title: Text('Quote: ${j.title}')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                '${j.passengers} passengers · ${j.bags} bags · ${j.vehicles} cars · ${TorontoTime.format(j.startsAt)}',
                style: const TextStyle(color: Palette.muted),
              ),
              const SizedBox(height: 4),
              Text(j.notes),
              const SizedBox(height: 16),
              DropdownButtonFormField<Category>(
                key: const Key('q-category'),
                isExpanded: true,
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Car class'),
                items: [for (final c in Category.values) DropdownMenuItem(value: c, child: Text(c.label))],
                onChanged: (c) => setState(() => _category = c),
              ),
              const SizedBox(height: 16),
              const Eyebrow('Lines, before tax'),
              for (var i = 0; i < _labels.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          key: Key('q-label-$i'),
                          controller: _labels[i],
                          maxLength: 120,
                          decoration: const InputDecoration(labelText: 'Description', counterText: ''),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          key: Key('q-amount-$i'),
                          controller: _amounts[i],
                          decoration: const InputDecoration(labelText: 'Amount (CA\$)'),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      IconButton(
                        key: Key('q-remove-$i'),
                        tooltip: 'Remove the line',
                        onPressed: _labels.length > 1
                            ? () {
                                final gone = [_labels.removeAt(i), _amounts.removeAt(i)];
                                setState(() {});
                                // The fields let go of these during the rebuild; dispose them after it.
                                WidgetsBinding.instance.addPostFrameCallback((_) {
                                  for (final c in gone) {
                                    c.dispose();
                                  }
                                });
                              }
                            : null,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('q-add-line'),
                  onPressed: _labels.length < 12 ? () => setState(_addLine) : null,
                  icon: const Icon(Icons.add),
                  label: const Text('Add a line'),
                ),
              ),
              if (sub != null && sub > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Subtotal ${formatCad(sub)} · HST 13% ${formatCad(taxOn(sub, quoteTaxBps))} · '
                    'Total ${formatCad(sub + taxOn(sub, quoteTaxBps))}',
                    key: const Key('q-total'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('q-days'),
                      controller: _days,
                      decoration: const InputDecoration(labelText: 'Valid for (days)'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('q-fee'),
                      controller: _fee,
                      decoration: const InputDecoration(labelText: 'Late cancellation fee (CA\$)'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('q-hours'),
                      controller: _hours,
                      decoration: const InputDecoration(labelText: 'Free cancellation until (hours before)'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('q-note'),
                controller: _note,
                maxLength: 500,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Note for the customer (optional)'),
              ),
              if (_problem != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _problem!,
                    key: const Key('q-problem'),
                    style: const TextStyle(color: Palette.danger),
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('q-send'),
                onPressed: _busy ? null : _send,
                child: Text(_busy ? 'Sending…' : 'Send the quote'),
              ),
              const SizedBox(height: 8),
              const Text(
                'The customer sees it in their app and can accept it until it expires. Payment is not connected '
                'yet: accepting books the journey without a charge.',
                style: TextStyle(color: Palette.muted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
