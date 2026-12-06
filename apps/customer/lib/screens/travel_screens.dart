import 'dart:async';

import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

/// Asks for a day between [first] and [last]. Null when cancelled.
typedef DayPick = Future<DateTime?> Function(BuildContext context, String title, DateTime first, DateTime last);

/// Asks for a time of day. Null when cancelled.
typedef ClockPick = Future<({int hour, int minute})?> Function(BuildContext context, String title);

Future<DateTime?> phoneDay(BuildContext context, String title, DateTime first, DateTime last) =>
    showDatePicker(context: context, firstDate: first, lastDate: last, initialDate: first, helpText: title);

Future<({int hour, int minute})?> phoneClock(BuildContext context, String title) async {
  final t = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 14, minute: 0), helpText: title);
  return t == null ? null : (hour: t.hour, minute: t.minute);
}

String _plural(int n, String one) => n == 1 ? '1 $one' : '$n ${one}s';

Color _stayColor(StayStatus s) => switch (s) {
      StayStatus.accepted || StayStatus.completed => Palette.ok,
      StayStatus.requested => Palette.gold,
      _ => Palette.muted,
    };

Color _travelColor(TravelStatus s) => switch (s) {
      TravelStatus.booked => Palette.ok,
      TravelStatus.quoted || TravelStatus.requested || TravelStatus.accepted => Palette.gold,
      _ => Palette.muted,
    };

/// The Travel tab: villas, private residences and yachts to ask for, the customer's stays, and hotels and flights
/// the desk finds.
class TravelScreen extends StatefulWidget {
  const TravelScreen({super.key, this.now, this.pickDay = phoneDay, this.pickClock = phoneClock});
  final DateTime Function()? now;
  final DayPick pickDay;
  final ClockPick pickClock;
  @override
  State<TravelScreen> createState() => TravelScreenState();
}

class TravelScreenState extends State<TravelScreen> {
  List<Listing>? _places;
  List<StayBooking> _stays = const [];
  List<TravelRequest> _travel = const [];
  ListingKind? _kind;
  ApiException? _error;
  String? _notice;
  bool _loading = false;
  final _scroll = ScrollController();

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_places == null && _error == null && !_loading) reload();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    _loading = true;
    try {
      final kind = _kind;
      final r = await (_api.browseStays(kind: kind), _api.myStays(), _api.myTravel()).wait;
      if (!mounted || kind != _kind) return;
      setState(() {
        _places = r.$1;
        _stays = r.$2;
        _travel = r.$3;
        _error = null;
      });
    } on ParallelWaitError<(List<Listing>?, List<StayBooking>?, List<TravelRequest>?),
        (AsyncError?, AsyncError?, AsyncError?)> catch (e) {
      final first = [e.errors.$1, e.errors.$2, e.errors.$3].nonNulls.first.error;
      if (mounted) setState(() => _error = first is ApiException ? first : const ApiException('Could not load. Try again.'));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      _loading = false;
    }
  }

  void _filter(ListingKind? k) {
    if (k == _kind) return;
    setState(() => _kind = k);
    reload();
  }

  /// Opened from the concierge: show this kind of place (null: every kind).
  void showKind(ListingKind? k) => k == _kind ? reload() : _filter(k);

  Future<void> _open(Widget screen, String sent) async {
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => screen));
    if (done == true && mounted) setState(() => _notice = sent);
    await reload();
    // What happened is said at the top: bring it on screen.
    if (done == true && mounted && _scroll.hasClients) _scroll.jumpTo(0);
  }

  Widget _stayCard(StayBooking b) => Card(
        key: Key('my-stay-${b.id}'),
        child: ListTile(
          title: Text(b.title),
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(b.when),
            Text(b.statusText, key: Key('my-stay-status-${b.id}'), style: TextStyle(color: _stayColor(b.status))),
          ]),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(StayScreen(booking: b), 'Cancelled.'),
        ),
      );

  Widget _travelCard(TravelRequest r) => Card(
        key: Key('my-travel-${r.id}'),
        child: ListTile(
          title: Text(r.title),
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.dates),
            Text(r.statusText, key: Key('my-travel-status-${r.id}'), style: TextStyle(color: _travelColor(r.status))),
          ]),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(TravelRequestScreen(request: r), 'Cancelled.'),
        ),
      );

  Widget _placeCard(Listing l) => Card(
        key: Key('place-${l.id}'),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _open(PlaceScreen(listingId: l.id, now: widget.now, pickDay: widget.pickDay,
              pickClock: widget.pickClock), 'Sent. The host answers in a day at most; you see it here.'),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.title, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('${l.kind.label} · ${l.area}${l.hostName == null ? '' : ' · ${l.hostName}'}',
                  style: const TextStyle(color: Palette.muted, fontSize: 13)),
              Text(l.summary, style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 4),
              Text(l.priceText, key: Key('place-price-${l.id}')),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final places = _places;
    return Scaffold(
      appBar: AppBar(title: const Text('Travel')),
      body: places == null
          ? (_error != null ? ErrorPanel(_error!, onRetry: reload) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: reload,
              child: ListView(controller: _scroll, padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
                if (_notice != null)
                  Padding(padding: const EdgeInsets.only(bottom: 8),
                      child: Text(_notice!, key: const Key('travel-notice'), style: const TextStyle(color: Palette.gold))),
                if (_stays.isNotEmpty || _travel.isNotEmpty) ...[
                  const Eyebrow('Your travel'),
                  for (final b in _stays) _stayCard(b),
                  for (final r in _travel) _travelCard(r),
                  const SizedBox(height: 16),
                ],
                const Eyebrow('Hotels and flights'),
                const Text('Tell the desk what you need; it comes back with options from hotels and airlines to choose from.',
                    style: TextStyle(color: Palette.muted)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  OutlinedButton.icon(key: const Key('ask-flight'),
                      onPressed: () => _open(TravelFormScreen(kind: TravelKind.flight, now: widget.now, pickDay: widget.pickDay),
                          'Sent to the desk. Its options come back here.'),
                      icon: const Icon(Icons.flight_outlined), label: const Text('A flight')),
                  OutlinedButton.icon(key: const Key('ask-hotel'),
                      onPressed: () => _open(TravelFormScreen(kind: TravelKind.hotel, now: widget.now, pickDay: widget.pickDay),
                          'Sent to the desk. Its options come back here.'),
                      icon: const Icon(Icons.hotel_outlined), label: const Text('A hotel')),
                ]),
                const SizedBox(height: 20),
                const Eyebrow('Places to stay'),
                Wrap(spacing: 8, children: [
                  ChoiceChip(key: const Key('kind-all'), label: const Text('All'), selected: _kind == null,
                      onSelected: (_) => _filter(null)),
                  for (final k in ListingKind.values)
                    ChoiceChip(key: Key('kind-${k.db}'), label: Text(k.label), selected: _kind == k,
                        onSelected: (_) => _filter(k)),
                ]),
                const SizedBox(height: 8),
                if (places.isEmpty)
                  const Text('Nothing to show here yet.', key: Key('no-places'), style: TextStyle(color: Palette.muted)),
                for (final l in places) _placeCard(l),
                const SizedBox(height: 12),
                const StandInNote('Nothing is charged in the app yet: prices are recorded with each request.'),
              ]),
            ),
    );
  }
}

/// A place: what it is, what is taken, choosing nights (or a start time and hours for a yacht), the price, and asking
/// the host.
class PlaceScreen extends StatefulWidget {
  const PlaceScreen({super.key, required this.listingId, this.now, this.pickDay = phoneDay, this.pickClock = phoneClock});
  final String listingId;
  final DateTime Function()? now;
  final DayPick pickDay;
  final ClockPick pickClock;
  @override
  State<PlaceScreen> createState() => _PlaceScreenState();
}

class _PlaceScreenState extends State<PlaceScreen> {
  Listing? _l;
  ApiException? _loadError;
  DateTime? _checkIn, _checkOut, _startsAt;
  int? _hours;
  int _guests = 2;
  final _note = TextEditingController();
  StayQuote? _quote;
  String? _error;
  bool _busy = false;
  int _asked = 0;

  /// Kept across retries of the same request, so a lost answer sent again is not a second request.
  String _key = const Uuid().v4();

  ConciergeApi get _api => ApiScope.of(context);
  DateTime get _today => TorontoTime.today(widget.now?.call());

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_l == null && _loadError == null) _load();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final l = await _api.stayListing(widget.listingId);
      if (!mounted) return;
      setState(() {
        _l = l;
        _loadError = null;
        _guests = _guests.clamp(1, l.maxGuests);
        _hours ??= l.kind.isCharter ? l.minUnits : null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Map<String, Object?>? get _choice {
    final l = _l;
    if (l == null) return null;
    if (l.kind.isCharter) {
      if (_startsAt == null || _hours == null) return null;
      return stayChoiceJson(l.kind, startsAt: _startsAt, hours: _hours, guests: _guests, note: _note.text);
    }
    if (_checkIn == null || _checkOut == null) return null;
    return stayChoiceJson(l.kind, checkIn: _checkIn, checkOut: _checkOut, guests: _guests, note: _note.text);
  }

  /// Something about the stay changed: a new request, and a new price.
  void _changed(void Function() change) {
    setState(() {
      change();
      _key = const Uuid().v4();
      _quote = null;
      _error = null;
    });
    _price();
  }

  Future<void> _price() async {
    final c = _choice;
    if (c == null) return;
    final asked = ++_asked;
    try {
      final q = await _api.quoteStay(widget.listingId, c);
      if (mounted && asked == _asked) setState(() => _quote = q);
    } on ApiException catch (e) {
      if (mounted && asked == _asked) setState(() => _error = e.message);
    }
  }

  Future<void> _pickCheckIn() async {
    final d = await widget.pickDay(context, 'The day you arrive', _today.add(const Duration(days: 1)),
        _today.add(const Duration(days: 365)));
    if (d == null) return;
    final day = DateTime.utc(d.year, d.month, d.day);
    _changed(() {
      _checkIn = day;
      final least = day.add(Duration(days: _l!.minUnits));
      if (_checkOut == null || !_checkOut!.isAfter(day)) _checkOut = least;
    });
  }

  Future<void> _pickCheckOut() async {
    final from = _checkIn ?? _today.add(const Duration(days: 1));
    final d = await widget.pickDay(context, 'The day you leave', from.add(const Duration(days: 1)),
        from.add(const Duration(days: 28)));
    if (d == null) return;
    _changed(() => _checkOut = DateTime.utc(d.year, d.month, d.day));
  }

  Future<void> _pickStart() async {
    final d = await widget.pickDay(context, 'The day of the charter', _today, _today.add(const Duration(days: 365)));
    if (d == null || !mounted) return;
    final t = await widget.pickClock(context, 'It starts at (Toronto)');
    if (t == null) return;
    final at = TorontoTime.toInstant(d, t.hour, t.minute);
    if (at == null) return setState(() => _error = 'That time does not exist in Toronto that day. Choose another.');
    _changed(() => _startsAt = at);
  }

  Future<void> _ask() async {
    final c = _choice, q = _quote;
    if (_busy || c == null || q == null) return;
    final problem = stayNoteProblem(_note.text);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _api.requestStay(widget.listingId, c, _key, q.total);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
      // The price or what is free may have changed: price it again; a different total is a different request.
      try {
        final fresh = await _api.quoteStay(widget.listingId, c);
        if (!mounted) return;
        setState(() {
          if (fresh.total != q.total) _key = const Uuid().v4();
          _quote = fresh;
        });
      } on ApiException {
        // The refusal above is what matters.
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _row(String key, String label, String value, VoidCallback onTap) => ListTile(
        key: Key(key),
        contentPadding: EdgeInsets.zero,
        title: Text(label, style: const TextStyle(color: Palette.muted, fontSize: 13)),
        subtitle: Text(value, style: const TextStyle(fontSize: 16)),
        trailing: const Icon(Icons.edit_calendar_outlined),
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) {
    final l = _l;
    if (l == null) {
      return Scaffold(
        appBar: AppBar(),
        body: _loadError != null
            ? ErrorPanel(_loadError!, onRetry: _load)
            : const Center(child: CircularProgressIndicator()),
      );
    }
    final q = _quote;
    final charter = l.kind.isCharter;
    return Scaffold(
      appBar: AppBar(title: Text(l.title)),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        Text('${l.kind.label} · ${l.area}${l.hostName == null ? '' : ' · ${l.hostName}'}',
            style: const TextStyle(color: Palette.muted)),
        Text(l.summary),
        if (l.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(l.description)),
        const SizedBox(height: 8),
        Text(l.priceText, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (l.feeMinor > 0) Text('${l.kind.feeLabel}: ${formatCad(l.feeMinor)} once', style: const TextStyle(fontSize: 13)),
        Text(l.cancelTerms, key: const Key('place-terms'), style: const TextStyle(color: Palette.muted, fontSize: 13)),
        if (l.takenDays.isNotEmpty || l.takenTimes.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Eyebrow('Not available'),
          for (final r in l.takenDays) Text(r.text, style: const TextStyle(fontSize: 13)),
          for (final t in l.takenTimes) Text(windowText(t.$1, t.$2), style: const TextStyle(fontSize: 13)),
        ],
        const SizedBox(height: 16),
        const Eyebrow('When'),
        if (!charter) ...[
          _row('check-in', 'Arrive (from 3 PM)', _checkIn == null ? 'Choose a day' : dayText(_checkIn!), _pickCheckIn),
          _row('check-out', 'Leave (by 11 AM)', _checkOut == null ? 'Choose a day' : dayText(_checkOut!), _pickCheckOut),
        ],
        if (charter) ...[
          _row('starts-at', 'Starts', _startsAt == null ? 'Choose a day and time' : TorontoTime.format(_startsAt!),
              _pickStart),
          DropdownButtonFormField<int>(
            key: const Key('hours'),
            initialValue: _hours,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Hours'),
            items: [for (var h = l.minUnits; h <= 12; h++) DropdownMenuItem(value: h, child: Text(_plural(h, 'hour')))],
            onChanged: (h) => _changed(() => _hours = h),
          ),
        ],
        DropdownButtonFormField<int>(
          key: const Key('guests'),
          initialValue: _guests,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Guests'),
          items: [for (var g = 1; g <= l.maxGuests; g++) DropdownMenuItem(value: g, child: Text(_plural(g, 'guest')))],
          onChanged: (g) => _changed(() => _guests = g ?? _guests),
        ),
        TextField(key: const Key('stay-note'), controller: _note, maxLength: 500, maxLines: 2,
            onChanged: (_) => setState(() => _key = const Uuid().v4()),
            decoration: const InputDecoration(labelText: 'A note for the host (optional)')),
        if (q != null) ...[
          const SizedBox(height: 8),
          for (final line in q.lines)
            Row(children: [
              Expanded(child: Text(line.label, style: const TextStyle(fontSize: 13))),
              Text(formatCad(line.amountMinor), style: const TextStyle(fontSize: 13)),
            ]),
          const Divider(),
          Row(children: [
            const Expanded(child: Text('Total', style: TextStyle(fontWeight: FontWeight.w600))),
            Text(formatCad(q.total), key: const Key('stay-total'), style: const TextStyle(fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 4),
          Text(q.cancelTerms, style: const TextStyle(color: Palette.muted, fontSize: 12)),
        ],
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, key: const Key('stay-error'), style: const TextStyle(color: Palette.danger))),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('ask-host'),
          onPressed: q == null || _busy ? null : _ask,
          child: Text(q == null
              ? (charter ? 'Choose when it starts' : 'Choose your dates')
              : _busy
                  ? 'Sending…'
                  : 'Ask the host · ${formatCad(q.total)}'),
        ),
        const SizedBox(height: 8),
        const Text('Nothing is booked until the host accepts, within a day. You get the address then. '
            'Cancelling is free while the host decides.', style: TextStyle(color: Palette.muted, fontSize: 12)),
        const SizedBox(height: 8),
        const StandInNote('Nothing is charged yet: the total is recorded with your request.'),
      ]),
    );
  }
}

/// One of the customer's stays: where it stands, what it costs, and cancelling (with its fee, if any).
class StayScreen extends StatefulWidget {
  const StayScreen({super.key, required this.booking});
  final StayBooking booking;
  @override
  State<StayScreen> createState() => _StayScreenState();
}

class _StayScreenState extends State<StayScreen> {
  late StayBooking _b = widget.booking;
  String? _error;
  bool _busy = false;

  Future<void> _cancel() async {
    if (_busy) return;
    final b = _b;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Cancel ${b.title}?'),
        content: Text(b.cancelMessage ?? ''),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          FilledButton(key: const Key('confirm-cancel-stay'), onPressed: () => Navigator.pop(c, true),
              child: Text(b.cancelFee > 0 ? 'Cancel · ${formatCad(b.cancelFee)}' : 'Cancel it')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = ApiScope.of(context);
    try {
      await api.cancelStay(b.id, b.cancelFee);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
      try {
        final fresh = (await api.myStays()).where((x) => x.id == b.id).firstOrNull;
        if (mounted && fresh != null) setState(() => _b = fresh);
      } on ApiException {
        // The refusal above is what matters.
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = _b;
    return Scaffold(
      appBar: AppBar(title: Text(b.title)),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        Text(b.statusText, key: const Key('stay-status'),
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: _stayColor(b.status))),
        if (b.status == StayStatus.requested)
          Text('The host answers by ${TorontoTime.format(b.respondBy)}.', style: const TextStyle(color: Palette.muted)),
        const SizedBox(height: 8),
        Text('${b.kind.label} · ${b.area}${b.hostName == null ? '' : ' · ${b.hostName}'}'),
        Text(b.when),
        if (b.checkIn != null) const Text('Arrive from 3 PM, leave by 11 AM.', style: TextStyle(color: Palette.muted, fontSize: 13)),
        Text(b.guestsText),
        if (b.address != null) Text(b.address!, key: const Key('stay-address')),
        if (b.note != null) Text('“${b.note}”', style: const TextStyle(fontStyle: FontStyle.italic)),
        const SizedBox(height: 12),
        for (final line in b.lines)
          Row(children: [
            Expanded(child: Text(line.label, style: const TextStyle(fontSize: 13))),
            Text(formatCad(line.amountMinor), style: const TextStyle(fontSize: 13)),
          ]),
        const Divider(),
        Row(children: [
          const Expanded(child: Text('Total', style: TextStyle(fontWeight: FontWeight.w600))),
          Text(formatCad(b.total), style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 4),
        Text(b.cancelTerms, style: const TextStyle(color: Palette.muted, fontSize: 12)),
        if (b.status.isOpen && b.cancelMessage != null)
          Padding(padding: const EdgeInsets.only(top: 8),
              child: Text(b.cancelMessage!, key: const Key('stay-cancel-message'), style: const TextStyle(fontSize: 13))),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, key: const Key('stay-cancel-error'), style: const TextStyle(color: Palette.danger))),
        if (b.canCancel)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: OutlinedButton(key: const Key('cancel-stay'), onPressed: _busy ? null : _cancel,
                child: Text(b.cancelFee > 0 ? 'Cancel · ${formatCad(b.cancelFee)} fee' : 'Cancel')),
          ),
        const SizedBox(height: 12),
        const StandInNote('Nothing is charged yet: the total and any cancellation fee are recorded.'),
      ]),
    );
  }
}

/// Ask the desk for a flight or a hotel.
class TravelFormScreen extends StatefulWidget {
  const TravelFormScreen({super.key, required this.kind, this.now, this.pickDay = phoneDay});
  final TravelKind kind;
  final DateTime Function()? now;
  final DayPick pickDay;
  @override
  State<TravelFormScreen> createState() => _TravelFormScreenState();
}

class _TravelFormScreenState extends State<TravelFormScreen> {
  late final TravelDraft _d = TravelDraft(kind: widget.kind);
  final _origin = TextEditingController(), _destination = TextEditingController();
  final _budget = TextEditingController(), _notes = TextEditingController();
  String? _error;
  bool _busy = false;
  String _key = const Uuid().v4();

  DateTime get _today => TorontoTime.today(widget.now?.call());
  bool get _flight => widget.kind == TravelKind.flight;

  @override
  void dispose() {
    for (final c in [_origin, _destination, _budget, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  void _changed(void Function() change) => setState(() {
        change();
        _key = const Uuid().v4();
      });

  Future<void> _pick(bool back) async {
    final from = back ? (_d.departOn ?? _today.add(const Duration(days: 1))) : _today.add(const Duration(days: 1));
    final d = await widget.pickDay(
        context,
        back ? (_flight ? 'The day you fly back' : 'The day you leave') : (_flight ? 'The day you fly' : 'The day you arrive'),
        back && !_flight ? from.add(const Duration(days: 1)) : from,
        from.add(Duration(days: back && !_flight ? 60 : 365)));
    if (d == null) return;
    final day = DateTime.utc(d.year, d.month, d.day);
    _changed(() {
      if (back) {
        _d.returnOn = day;
      } else {
        _d.departOn = day;
        if (_d.returnOn != null && _d.returnOn!.isBefore(day)) _d.returnOn = null;
      }
    });
  }

  Future<void> _send() async {
    if (_busy) return;
    _d
      ..origin = _origin.text
      ..destination = _destination.text
      ..budget = _budget.text
      ..notes = _notes.text;
    final problem = travelProblem(_d, today: _today);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ApiScope.of(context).requestTravel(_d, _key);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _day(String key, String label, DateTime? value, String empty, VoidCallback onTap, {VoidCallback? clear}) =>
      ListTile(
        key: Key(key),
        contentPadding: EdgeInsets.zero,
        title: Text(label, style: const TextStyle(color: Palette.muted, fontSize: 13)),
        subtitle: Text(value == null ? empty : dayText(value), style: const TextStyle(fontSize: 16)),
        trailing: value != null && clear != null
            ? IconButton(key: Key('clear-$key'), tooltip: 'One way', onPressed: clear, icon: const Icon(Icons.close))
            : const Icon(Icons.edit_calendar_outlined),
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(_flight ? 'Ask for a flight' : 'Ask for a hotel')),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
          Text(_flight
              ? 'The desk finds seats with the airlines and comes back with options and their terms.'
              : 'The desk finds rooms with hotels and comes back with options and their terms.',
              style: const TextStyle(color: Palette.muted)),
          if (_flight)
            TextField(key: const Key('t-origin'), controller: _origin, maxLength: 120,
                onChanged: (_) => _changed(() {}), decoration: const InputDecoration(labelText: 'Flying from')),
          TextField(key: const Key('t-destination'), controller: _destination, maxLength: 120,
              onChanged: (_) => _changed(() {}),
              decoration: InputDecoration(labelText: _flight ? 'Flying to' : 'City or hotel')),
          _day('t-depart', _flight ? 'Fly on' : 'Arrive', _d.departOn, 'Choose a day', () => _pick(false)),
          _day('t-return', _flight ? 'Fly back (optional)' : 'Leave', _d.returnOn,
              _flight ? 'One way' : 'Choose a day', () => _pick(true),
              clear: _flight ? () => _changed(() => _d.returnOn = null) : null),
          DropdownButtonFormField<int>(
            key: const Key('t-travellers'),
            initialValue: _d.travellers,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Travellers'),
            items: [for (var i = 1; i <= 20; i++) DropdownMenuItem(value: i, child: Text('$i'))],
            onChanged: (n) => _changed(() => _d.travellers = n ?? _d.travellers),
          ),
          if (!_flight)
            DropdownButtonFormField<int>(
              key: const Key('t-rooms'),
              initialValue: _d.rooms,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Rooms'),
              items: [for (var i = 1; i <= 10; i++) DropdownMenuItem(value: i, child: Text('$i'))],
              onChanged: (n) => _changed(() => _d.rooms = n ?? _d.rooms),
            ),
          if (_flight)
            DropdownButtonFormField<Cabin>(
              key: const Key('t-cabin'),
              initialValue: _d.cabin,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Cabin'),
              items: [for (final c in Cabin.values) DropdownMenuItem(value: c, child: Text(c.label))],
              onChanged: (c) => _changed(() => _d.cabin = c ?? _d.cabin),
            ),
          TextField(key: const Key('t-budget'), controller: _budget, onChanged: (_) => _changed(() {}),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Budget in all (CA\$, optional)')),
          TextField(key: const Key('t-notes'), controller: _notes, maxLength: 1000, maxLines: 3,
              onChanged: (_) => _changed(() {}),
              decoration: const InputDecoration(labelText: 'Anything the desk should know (optional)')),
          if (_error != null)
            Padding(padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, key: const Key('t-error'), style: const TextStyle(color: Palette.danger))),
          const SizedBox(height: 16),
          FilledButton(key: const Key('t-send'), onPressed: _busy ? null : _send,
              child: Text(_busy ? 'Sending…' : 'Send to the desk')),
          const SizedBox(height: 8),
          const StandInNote('Nothing is booked or charged from here: the desk books what you accept with the supplier.'),
        ]),
      );
}

/// A hotel or flight request: the desk's options to accept, and cancelling while nothing is booked.
class TravelRequestScreen extends StatefulWidget {
  const TravelRequestScreen({super.key, required this.request});
  final TravelRequest request;
  @override
  State<TravelRequestScreen> createState() => _TravelRequestScreenState();
}

class _TravelRequestScreenState extends State<TravelRequestScreen> {
  late TravelRequest _r = widget.request;
  String? _error, _notice;
  bool _busy = false;

  Future<void> _reload() async {
    try {
      final fresh = (await ApiScope.of(context).myTravel()).where((x) => x.id == _r.id).firstOrNull;
      if (mounted && fresh != null) setState(() => _r = fresh);
    } on ApiException {
      // What was shown stays; the last answer is on screen.
    }
  }

  Future<void> _do(Future<void> Function(ConciergeApi api) call, String done, {bool leave = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final api = ApiScope.of(context);
    try {
      await call(api);
      if (!mounted) return;
      if (leave) return Navigator.of(context).pop(true);
      setState(() => _notice = done);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _reload();
  }

  Future<void> _accept(TravelQuote q) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Accept ${q.supplier} · ${formatCad(q.total)}?'),
        content: Text('${q.terms}\n\nThe desk books it with ${q.supplier}; the other options are withdrawn.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Back')),
          FilledButton(key: const Key('confirm-accept-quote'), onPressed: () => Navigator.pop(c, true),
              child: const Text('Accept')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _do((api) => api.acceptTravelQuote(q.id, q.total), 'Accepted. The desk books it and sends you the reference.');
  }

  Future<void> _cancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Cancel this request?'),
        content: const Text('Nothing is booked yet, so cancelling is free.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          FilledButton(key: const Key('confirm-cancel-travel'), onPressed: () => Navigator.pop(c, true),
              child: const Text('Cancel it')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _do((api) => api.cancelTravel(_r.id), 'Cancelled.', leave: true);
  }

  Widget _quote(TravelQuote q) => Card(
        key: Key('quote-${q.id}'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(q.supplier, style: const TextStyle(fontWeight: FontWeight.w600)),
            for (final l in q.lines)
              Row(children: [
                Expanded(child: Text(l.label, style: const TextStyle(fontSize: 13))),
                Text(formatCad(l.amountMinor), style: const TextStyle(fontSize: 13)),
              ]),
            const Divider(),
            Text('Total ${formatCad(q.total)}', key: Key('quote-total-${q.id}'),
                style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(q.terms, style: const TextStyle(color: Palette.muted, fontSize: 12)),
            const SizedBox(height: 4),
            Text(switch (q.status) {
              'open' => 'Valid until ${TorontoTime.format(q.validUntil)}',
              'accepted' => 'Accepted',
              'expired' => 'Expired',
              _ => 'No longer available',
            }, key: Key('quote-status-${q.id}'), style: const TextStyle(fontSize: 12)),
            if (q.canAccept && _r.status == TravelStatus.quoted)
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(key: Key('accept-quote-${q.id}'), onPressed: _busy ? null : () => _accept(q),
                    child: Text('Accept · ${formatCad(q.total)}')),
              ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return Scaffold(
      appBar: AppBar(title: Text(r.title)),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        Text(r.statusText, key: const Key('travel-status'),
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: _travelColor(r.status))),
        const SizedBox(height: 8),
        Text(r.dates),
        Text(r.party),
        if (r.budget != null) Text('Budget ${formatCad(r.budget)}'),
        if (r.notes.isNotEmpty) Text('“${r.notes}”', style: const TextStyle(fontStyle: FontStyle.italic)),
        if (_notice != null)
          Padding(padding: const EdgeInsets.only(top: 12),
              child: Text(_notice!, key: const Key('travel-request-notice'), style: const TextStyle(color: Palette.gold))),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, key: const Key('travel-request-error'), style: const TextStyle(color: Palette.danger))),
        const SizedBox(height: 16),
        if (r.quotes.isNotEmpty) const Eyebrow('Options from the desk'),
        if (r.quotes.isEmpty && r.status == TravelStatus.requested)
          const Text('The desk is looking. Its options appear here.', style: TextStyle(color: Palette.muted)),
        for (final q in r.quotes) _quote(q),
        if (r.canCancel)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: OutlinedButton(key: const Key('cancel-travel'), onPressed: _busy ? null : _cancel,
                child: const Text('Cancel the request')),
          ),
        if (r.status == TravelStatus.accepted)
          const Padding(padding: EdgeInsets.only(top: 12),
              child: Text('Being booked with the supplier: to change or cancel it, ask the desk.',
                  style: TextStyle(color: Palette.muted))),
        const SizedBox(height: 12),
        const StandInNote('Nothing is charged in the app: the desk books it with the supplier and settles it with you.'),
      ]),
    );
  }
}
