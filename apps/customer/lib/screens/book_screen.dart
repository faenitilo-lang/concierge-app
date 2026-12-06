import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'journey_request_screen.dart';
import 'notices_open.dart';
import 'place_picker.dart';
import 'ride_screen.dart';

/// Book a ride: where, which car, when; the database prices it; the customer books exactly that price.
class BookScreen extends StatefulWidget {
  const BookScreen({super.key, required this.onBooked, this.now, this.initial, this.eventId});
  final VoidCallback onBooked;

  /// A ride the concierge prepared (opened from the chat): the customer checks it and books it here.
  final BookingDraft? initial;

  /// The BottlesUp event the ride is for: linked once it is booked.
  final String? eventId;

  /// The clock (tests pass one).
  final DateTime Function()? now;
  @override
  State<BookScreen> createState() => _BookScreenState();
}

class _BookScreenState extends State<BookScreen> {
  late final BookingDraft _draft = widget.initial ?? BookingDraft();
  late final TextEditingController _note = TextEditingController(text: _draft.note);
  Quote? _quote;

  /// One key per booking attempt: kept across retries of the same draft (so a lost answer never books twice),
  /// replaced whenever the draft changes or a booking succeeds.
  String _key = const Uuid().v4();
  bool _busy = false;
  List<String> _problems = const [];
  String? _error;

  List<BusinessAccountSummary> _accounts = const [];
  bool _accountsAsked = false;

  /// What the wallet held when the ride was priced (0 when it could not be read: credit is then not offered).
  Minor _walletCredit = 0;
  bool _useCredit = false;

  /// The credit this booking would use: all of the wallet up to the price, never on a business account.
  Minor get _credit => _useCredit && _quote != null
      ? creditFor(_walletCredit, _quote!.total, businessAccount: _draft.businessAccountId != null)
      : 0;

  DateTime _now() => (widget.now ?? DateTime.now)();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// The note does not change the price, so the price shown stays; it is another booking though (a new key), so a
  /// retry never books the ride with the note it had before.
  void _changeNote(String v) => setState(() {
        _draft.note = v;
        _error = null;
        _key = const Uuid().v4();
      });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_accountsAsked) {
      _accountsAsked = true;
      _loadAccounts();
    }
  }

  /// Only to offer "Bill to". If it fails the ride is booked personally, which is always possible; the Account tab
  /// shows the failure.
  Future<void> _loadAccounts() async {
    try {
      final a = await ApiScope.of(context).myBusinessAccounts();
      if (mounted) setState(() => _accounts = [for (final x in a) if (x.usable) x]);
    } on ApiException {
      // Shown on the Account tab.
    }
  }

  Future<void> _bespoke() async {
    final sent = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => JourneyRequestScreen(accounts: _accounts, now: widget.now)));
    if (sent == true) widget.onBooked();
  }

  void _change(void Function() f) => setState(() {
        f();
        _quote = null;
        _problems = const [];
        _error = null;
        _key = const Uuid().v4();
      });

  Future<void> _price() async {
    if (_busy) return;
    final problems = bookingProblems(_draft, now: _now());
    if (problems.isNotEmpty) return setState(() => _problems = problems);
    setState(() {
      _busy = true;
      _error = null;
      _problems = const [];
    });
    final api = ApiScope.of(context);
    try {
      final q = await api.quote(_draft);
      if (q.bookable && _draft.businessAccountId == null) await _readWallet(api);
      if (!mounted) return;
      setState(() {
        if (q.bookable) {
          _quote = q;
        } else {
          _problems = q.errors;
        }
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Only to offer credit: if it cannot be read, the ride is booked without it, which is always possible.
  Future<void> _readWallet(ConciergeApi api) async {
    try {
      final w = await api.myWallet();
      _walletCredit = w.credit;
    } on ApiException {
      _walletCredit = 0;
    }
  }

  Future<void> _book() async {
    final q = _quote;
    if (_busy || q == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = ApiScope.of(context);
    _draft.creditMinor = _credit;
    try {
      final r = await api.book(_draft, _key, q.total);
      if (!mounted) return;
      final booked = r.rideId;
      setState(() {
        _quote = null;
        _useCredit = false;
        _draft.creditMinor = 0;
        _key = const Uuid().v4();
      });
      if (widget.eventId != null) {
        try {
          await api.linkRideEvent(booked, widget.eventId!);
        } on ApiException {
          // The ride is booked; its page offers the event again.
        }
        if (!mounted) return;
      }
      widget.onBooked();
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RideScreen(rideId: booked)));
    } on ApiException catch (e) {
      // The wallet changed since it was read: read it again, so the credit shown is what it holds now.
      final walletChanged = e.message.startsWith('Your wallet has');
      if (walletChanged) await _readWallet(api);
      if (!mounted) return;
      setState(() {
        _error = e.message;
        // A changed price must be seen again before booking; the same key stays for a retry of the same price.
        if (e.message.startsWith('The price has changed')) _quote = null;
        if (walletChanged) _key = const Uuid().v4();
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickWhen() async {
    final today = TorontoTime.today(_now());
    final date = await showDatePicker(context: context, firstDate: today, lastDate: today.add(const Duration(days: 180)),
        initialDate: today, helpText: 'Pickup date (Toronto)');
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 19, minute: 0),
        helpText: 'Pickup time (Toronto)');
    if (time == null || !mounted) return;
    final at = TorontoTime.toInstant(date, time.hour, time.minute);
    if (at == null) {
      setState(() => _error = 'That time does not exist in Toronto that day (the clocks go forward). Choose another.');
      return;
    }
    _change(() => _draft.pickupAt = at);
  }

  @override
  Widget build(BuildContext context) {
    final d = _draft;
    final c = d.category;
    final minH = minHoursByCategory[c]!;
    return Scaffold(
      appBar: AppBar(title: const Wordmark(size: 18), actions: const [CustomerBell()]),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        Text('Where to?', style: Theme.of(context).textTheme.headlineMedium),
        if (widget.initial != null) ...[
          const SizedBox(height: 8),
          Text(
            widget.eventId != null
                ? 'Prepared by the concierge for a BottlesUp event. Check every detail and the price before you book; '
                    'the ride is linked to the event once it is booked.'
                : 'Prepared by the concierge. Check every detail and the price before you book.',
            key: const Key('prefilled-note'),
            style: const TextStyle(color: Palette.muted),
          ),
        ],
        const SizedBox(height: 8),
        TextButton.icon(
          key: const Key('bespoke'),
          style: TextButton.styleFrom(alignment: Alignment.centerLeft, padding: EdgeInsets.zero),
          onPressed: _bespoke,
          icon: const Icon(Icons.auto_awesome_outlined, size: 18),
          label: const Text('Weddings, airport meet and greet, groups: ask for a quote'),
        ),
        const SizedBox(height: 10),
        SegmentedButton<BookingMode>(
          segments: const [
            ButtonSegment(value: BookingMode.now, label: Text('Ride now')),
            ButtonSegment(value: BookingMode.reserve, label: Text('Reserve')),
          ],
          selected: {d.mode},
          onSelectionChanged: (s) => _change(() => d.mode = s.first),
        ),
        const SizedBox(height: 10),
        SegmentedButton<BookingKind>(
          segments: const [
            ButtonSegment(value: BookingKind.trip, label: Text('One way')),
            ButtonSegment(value: BookingKind.hourly, label: Text('By the hour')),
          ],
          selected: {d.kind},
          onSelectionChanged: (s) => _change(() {
            d.kind = s.first;
            if (d.kind == BookingKind.hourly) d.hours ??= minH;
          }),
        ),
        const SizedBox(height: 18),
        _PlaceRow(key: const Key('pickup'), label: 'Pickup', place: d.pickup, onTap: () async {
          final p = await pickPlace(context, 'Pickup');
          if (p != null) _change(() => d.pickup = p);
        }),
        if (d.kind == BookingKind.trip) ...[
          const SizedBox(height: 10),
          _PlaceRow(key: const Key('dropoff'), label: 'Destination', place: d.dropoff, onTap: () async {
            final p = await pickPlace(context, 'Destination');
            if (p != null) _change(() => d.dropoff = p);
          }),
        ],
        if (d.mode == BookingMode.reserve) ...[
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              key: const Key('when'),
              leading: const Icon(Icons.schedule),
              title: Text(d.pickupAt == null ? 'Choose a date and time' : TorontoTime.format(d.pickupAt!)),
              subtitle: const Text('Toronto time · at least 60 minutes ahead'),
              onTap: _pickWhen,
            ),
          ),
        ],
        const SizedBox(height: 24),
        const Eyebrow('Car'),
        for (final cat in Category.values) ...[
          _CarCard(category: cat, selected: cat == c, onTap: () => _change(() {
            d.category = cat;
            if (d.kind == BookingKind.hourly && (d.hours ?? 0) < minHoursByCategory[cat]!) {
              d.hours = minHoursByCategory[cat];
            }
          })),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 16),
        _Stepper(label: 'Passengers', value: d.passengers, min: 1, max: c.seats, onChanged: (v) => _change(() => d.passengers = v)),
        _Stepper(label: 'Bags', value: d.bags, min: 0, max: c.bags, onChanged: (v) => _change(() => d.bags = v)),
        if (d.kind == BookingKind.hourly)
          _Stepper(label: 'Hours (minimum $minH)', value: d.hours ?? minH, min: minH, max: 12,
              onChanged: (v) => _change(() => d.hours = v)),
        if (_accounts.isNotEmpty)
          DropdownButtonFormField<String?>(
            key: const Key('bill-to'),
            isExpanded: true,
            initialValue: d.businessAccountId,
            decoration: const InputDecoration(labelText: 'Bill to'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Me')),
              for (final a in _accounts) DropdownMenuItem(value: a.id, child: Text(a.name)),
            ],
            onChanged: (v) => _change(() => d.businessAccountId = v),
          ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('ride-note'),
          controller: _note,
          maxLength: rideNoteMax,
          minLines: 1,
          maxLines: 3,
          onChanged: _changeNote,
          decoration: const InputDecoration(
            labelText: 'Note for the chauffeur (optional)',
            hintText: 'Flight number, name for the sign, child seat',
          ),
        ),
        const SizedBox(height: 8),
        for (final p in _problems)
          Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(p, style: const TextStyle(color: Palette.danger))),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error!, key: const Key('book-error'),
              style: const TextStyle(color: Palette.danger))),
        if (_quote == null)
          FilledButton(key: const Key('see-price'), onPressed: _busy ? null : _price,
              child: Text(_busy ? 'Pricing…' : 'See the price'))
        else
          _QuoteCard(
            quote: _quote!,
            busy: _busy,
            onBook: _book,
            now: _now(),
            walletCredit: d.businessAccountId == null ? _walletCredit : 0,
            credit: _credit,
            onUseCredit: (v) => setState(() {
              _useCredit = v;
              _error = null;
              _key = const Uuid().v4();
            }),
          ),
      ]),
    );
  }
}

class _QuoteCard extends StatelessWidget {
  const _QuoteCard({required this.quote, required this.busy, required this.onBook, required this.now,
      required this.walletCredit, required this.credit, required this.onUseCredit});
  final Quote quote;
  final bool busy;
  final VoidCallback onBook;
  final DateTime now;

  /// What the wallet holds (0: credit is not offered), and how much of it this booking uses.
  final Minor walletCredit, credit;
  final ValueChanged<bool> onUseCredit;
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (quote.pickupAt != null) ...[
              Text('Pickup ${TorontoTime.format(quote.pickupAt!)}', style: const TextStyle(color: Palette.muted)),
              const SizedBox(height: 12),
            ],
            PriceLines(lines: quote.lines, total: quote.total),
            if (walletCredit > 0) ...[
              SwitchListTile(
                key: const Key('use-credit'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Use wallet credit'),
                subtitle: Text('${formatCad(walletCredit)} in your wallet'),
                value: credit > 0,
                onChanged: busy ? null : onUseCredit,
              ),
              if (credit > 0) ...[
                _Line('Wallet credit', '-${formatCad(credit)}'),
                _Line('To pay', formatCad(quote.total - credit), key: const Key('to-pay'), bold: true),
              ],
            ],
            const SizedBox(height: 14),
            Text(quote.cancelFeeMinor == 0
                ? 'Free cancellation.'
                : 'Free cancellation until ${quote.freeCancelMinutes} minutes before pickup; after that, '
                    '${formatCad(quote.cancelFeeMinor)} once a chauffeur is assigned.',
                key: const Key('cancel-terms'), style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            const StandInNote('Distance and time are estimated until maps are connected. Payment is not connected '
                'yet: booking records the price and nothing is charged.'),
            const SizedBox(height: 16),
            FilledButton(key: const Key('book'), onPressed: busy ? null : onBook,
                child: Text(busy
                    ? 'Booking…'
                    : credit > 0
                        ? 'Book · ${formatCad(quote.total - credit)} to pay'
                        : 'Book · ${formatCad(quote.total)}')),
          ]),
        ),
      );
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.amount, {super.key, this.bold = false});
  final String label, amount;
  final bool bold;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(child: Text(label, style: TextStyle(color: bold ? null : Palette.muted))),
          Text(amount, style: TextStyle(fontWeight: bold ? FontWeight.w600 : null)),
        ]),
      );
}

class _PlaceRow extends StatelessWidget {
  const _PlaceRow({super.key, required this.label, required this.place, required this.onTap});
  final String label;
  final Place? place;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          leading: Icon(label == 'Pickup' ? Icons.trip_origin : Icons.place_outlined),
          title: Text(place?.label ?? label, style: TextStyle(color: place == null ? Palette.muted : null)),
          subtitle: place == null ? null : Text(place!.address, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        ),
      );
}

class _CarCard extends StatelessWidget {
  const _CarCard({required this.category, required this.selected, required this.onTap});
  final Category category;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: selected ? Palette.gold : Theme.of(context).colorScheme.outline, width: selected ? 1.5 : 1)),
        child: InkWell(
          key: Key('car-${category.db}'),
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(category.label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                  const SizedBox(height: 4),
                  Text(category.examples, style: const TextStyle(fontSize: 12, color: Palette.muted)),
                ]),
              ),
              Text('${category.seats} seats', style: const TextStyle(fontSize: 12, color: Palette.muted)),
              if (selected) const Padding(padding: EdgeInsets.only(left: 8), child: Icon(Icons.check_circle, color: Palette.gold)),
            ]),
          ),
        ),
      );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.label, required this.value, required this.min, required this.max, required this.onChanged});
  final String label;
  final int value, min, max;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(child: Text(label)),
        IconButton(key: Key('$label-minus'), onPressed: value > min ? () => onChanged(value - 1) : null,
            icon: const Icon(Icons.remove_circle_outline)),
        SizedBox(width: 28, child: Text('$value', key: Key('$label-value'), textAlign: TextAlign.center)),
        IconButton(key: Key('$label-plus'), onPressed: value < max ? () => onChanged(value + 1) : null,
            icon: const Icon(Icons.add_circle_outline)),
      ]);
}
