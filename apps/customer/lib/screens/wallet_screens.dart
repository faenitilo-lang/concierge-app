import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'place_picker.dart';

/// The wallet on the Account tab: credit and points at a glance, opening the wallet and the weekly schedules.
class WalletSection extends StatefulWidget {
  const WalletSection({super.key, this.now, this.pickTime, this.pickDate});
  final DateTime Function()? now;
  final TimePick? pickTime;
  final DatePick? pickDate;
  @override
  State<WalletSection> createState() => _WalletSectionState();
}

class _WalletSectionState extends State<WalletSection> {
  Wallet? _wallet;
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
      final w = await ApiScope.of(context).myWallet();
      if (mounted) {
        setState(() {
          _wallet = w;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final w = _wallet;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Eyebrow('Wallet'),
        if (w == null && _error != null)
          ErrorPanel(_error!, onRetry: _load)
        else
          Card(
            child: ListTile(
              key: const Key('open-wallet'),
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: Text(w == null ? 'Wallet' : '${formatCad(w.credit)} credit · ${formatPoints(w.points)}'),
              subtitle: Text(
                w?.plan?.active ?? false ? 'Plan: ${w!.plan!.plan.name}' : 'Points, credit and monthly plans',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(const WalletScreen()),
            ),
          ),
        Card(
          child: ListTile(
            key: const Key('open-schedules'),
            leading: const Icon(Icons.event_repeat_outlined),
            title: const Text('Weekly schedules'),
            subtitle: const Text('The same trip on the same days, booked a week ahead'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(SchedulesScreen(now: widget.now, pickTime: widget.pickTime, pickDate: widget.pickDate)),
          ),
        ),
      ],
    );
  }
}

/// Reads [load] and shows it, with an error panel and pull to refresh.
class _Loaded<T> extends StatefulWidget {
  const _Loaded({super.key, required this.load, required this.builder});
  final Future<T> Function(ConciergeApi api) load;
  final Widget Function(BuildContext context, T value, Future<void> Function() reload) builder;
  @override
  State<_Loaded<T>> createState() => _LoadedState<T>();
}

class _LoadedState<T> extends State<_Loaded<T>> {
  T? _value;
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
      final v = await widget.load(ApiScope.of(context));
      if (mounted) {
        setState(() {
          _value = v;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = _value;
    if (v != null) return widget.builder(context, v, _load);
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: ErrorPanel(_error!, onRetry: _load),
      );
    }
    return const Center(child: CircularProgressIndicator());
  }
}

/// Shows what happened, replacing any older message.
void _say(BuildContext context, String text, {Key? key}) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text, key: key)));

Future<bool> _confirm(BuildContext context, String title, String body, String action, {String key = 'confirm'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')),
          FilledButton(key: Key(key), onPressed: () => Navigator.pop(c, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

/// The last day credit can be used: it lasts until midnight Toronto time at the start of [expiresAt]'s day.
String useBy(DateTime expiresAt) {
  final t = TorontoTime.of(expiresAt.subtract(const Duration(minutes: 1)));
  return shortDate(DateTime(t.year, t.month, t.day));
}

class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key});
  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  final _loaded = GlobalKey<_LoadedState<Wallet>>();

  /// Kept across retries of the same redemption, so a lost answer sent again is one redemption.
  String _redeemKey = const Uuid().v4();
  bool _busy = false;

  Future<void> _reload() async => _loaded.currentState?._load();

  Future<void> _run(Future<String?> Function(ConciergeApi api) action) async {
    if (_busy) return;
    final api = ApiScope.of(context);
    setState(() => _busy = true);
    try {
      final done = await action(api);
      if (!mounted) return;
      if (done != null) _say(context, done, key: const Key('wallet-done'));
      await _reload();
    } on ApiException catch (e) {
      if (!mounted) return;
      _say(context, e.message, key: const Key('wallet-error'));
      await _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _redeem(Wallet w) async {
    final pts = w.redeemable;
    final ok = await _confirm(
      context,
      'Use ${formatPoints(pts)}',
      'They become ${formatCad(w.valueOf(pts))} of wallet credit for rides. This cannot be undone.',
      'Turn into credit',
      key: 'confirm-redeem',
    );
    if (!ok || !mounted) return;
    await _run((api) async {
      final r = await api.redeemPoints(pts, _redeemKey);
      _redeemKey = const Uuid().v4();
      return r.already ? 'Already done.' : '${formatCad(r.value)} added to your wallet.';
    });
  }

  Future<void> _subscribe(PlanOffer p) async {
    final ok = await _confirm(
      context,
      'Choose ${p.name}',
      'The first month is ${formatCad(p.total)} (${formatCad(p.price)} + tax). Its ${formatCad(p.credit)} of credit '
          'arrives once the CONCIERGE desk records your payment. You can end the plan at any time; a month not yet '
          'paid is then not owed.',
      'Choose ${p.name}',
      key: 'confirm-plan',
    );
    if (!ok || !mounted) return;
    await _run((api) async {
      await api.subscribePlan(p.id, p.total);
      return 'You chose ${p.name}.';
    });
  }

  Future<void> _endPlan(Subscription s) async {
    final ok = await _confirm(
      context,
      'End ${s.plan.name}',
      'No more months start. A month not yet paid is not owed. Credit already in your wallet stays until it expires.',
      'End the plan',
      key: 'confirm-end-plan',
    );
    if (!ok || !mounted) return;
    await _run((api) async {
      await api.cancelPlan();
      return 'Your plan has ended.';
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Wallet')),
    body: _Loaded<Wallet>(
      key: _loaded,
      load: (api) => api.myWallet(),
      builder: (context, w, reload) => RefreshIndicator(
        onRefresh: reload,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            const Eyebrow('Credit'),
            Text(formatCad(w.credit), key: const Key('credit'), style: Theme.of(context).textTheme.headlineMedium),
            const Text(
              'Choose to use it when you book. The credit that runs out first is used first; a cancelled ride gives it '
              'back, less any cancellation fee.',
              style: TextStyle(color: Palette.muted),
            ),
            for (final l in w.credits)
              ListTile(
                key: Key('lot-${l.id}'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.label),
                subtitle: Text(
                  [
                    if (l.remaining != l.amount) '${formatCad(l.remaining)} left of ${formatCad(l.amount)}',
                    l.expiresAt == null ? 'Does not expire' : 'Use by ${useBy(l.expiresAt!)}',
                  ].join(' · '),
                ),
                trailing: Text(formatCad(l.remaining)),
              ),
            const SizedBox(height: 20),
            const Eyebrow('Points'),
            Text(formatPoints(w.points), key: const Key('points'), style: Theme.of(context).textTheme.titleLarge),
            Text('You earn ${w.earnRate}.', style: const TextStyle(color: Palette.muted)),
            const SizedBox(height: 8),
            if (w.redeemable > 0)
              FilledButton(
                key: const Key('redeem'),
                onPressed: _busy ? null : () => _redeem(w),
                child: Text('Turn ${formatPoints(w.redeemable)} into ${formatCad(w.valueOf(w.redeemable))}'),
              )
            else
              Text(
                'Every ${formatPoints(w.redeemBlock)} becomes ${formatCad(w.redeemValue)} of credit.',
                key: const Key('redeem-later'),
              ),
            const SizedBox(height: 24),
            const Eyebrow('Monthly plan'),
            ..._planPart(w),
            const SizedBox(height: 12),
            const StandInNote(
              'Payment is not connected yet: plan months are paid by transfer or cheque, and the desk records the '
              'payment. Nothing is charged to a card.',
            ),
            const SizedBox(height: 24),
            const Eyebrow('Activity'),
            if (w.activity.isEmpty) const Text('Nothing yet.', style: TextStyle(color: Palette.muted)),
            for (final a in w.activity)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(a.label),
                subtitle: Text(TorontoTime.format(a.at)),
                trailing: Text(
                  a.amountText,
                  style: TextStyle(color: a.amount < 0 ? Palette.muted : null, fontWeight: FontWeight.w600),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  List<Widget> _planPart(Wallet w) {
    final s = w.plan;
    if (s != null && s.active) {
      return [
        Card(
          key: const Key('my-plan'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.plan.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                Text('${s.plan.priceText} · ${s.plan.summary}', style: const TextStyle(color: Palette.muted)),
                const SizedBox(height: 8),
                Text(s.statusText, key: const Key('plan-status')),
                if (s.periods.length > 1) ...[
                  const SizedBox(height: 8),
                  for (final p in s.periods.skip(1))
                    Text('${p.range}: ${p.status.label}', style: const TextStyle(fontSize: 13, color: Palette.muted)),
                ],
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton(
                    key: const Key('end-plan'),
                    onPressed: _busy ? null : () => _endPlan(s),
                    child: const Text('End the plan'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ];
    }
    return [
      if (s != null) Text('${s.plan.name}: ${s.statusText}', key: const Key('plan-status')),
      if (w.plans.isEmpty) const Text('No plans are offered right now.', style: TextStyle(color: Palette.muted)),
      for (final p in w.plans)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                if (p.description.isNotEmpty) Text(p.description),
                const SizedBox(height: 4),
                Text(p.summary, style: const TextStyle(color: Palette.muted)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: Text(p.priceText)),
                    FilledButton(
                      key: Key('choose-${p.id}'),
                      style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                      onPressed: _busy ? null : () => _subscribe(p),
                      child: const Text('Choose'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
    ];
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Weekly schedules
// ---------------------------------------------------------------------------------------------------------------

/// Asks for a time of day. Null when cancelled.
typedef TimePick = Future<({int hour, int minute})?> Function(BuildContext context);

/// Asks for a date between [first] and [last]. Null when cancelled.
typedef DatePick = Future<DateTime?> Function(BuildContext context, String title, DateTime first, DateTime last);

Future<({int hour, int minute})?> _phoneTime(BuildContext context) async {
  final t = await showTimePicker(
    context: context,
    initialTime: const TimeOfDay(hour: 8, minute: 0),
    helpText: 'Pickup time (Toronto)',
  );
  return t == null ? null : (hour: t.hour, minute: t.minute);
}

Future<DateTime?> _phoneDate(BuildContext context, String title, DateTime first, DateTime last) =>
    showDatePicker(context: context, firstDate: first, lastDate: last, initialDate: first, helpText: title);

class SchedulesScreen extends StatefulWidget {
  const SchedulesScreen({super.key, this.now, this.pickTime, this.pickDate});
  final DateTime Function()? now;
  final TimePick? pickTime;
  final DatePick? pickDate;
  @override
  State<SchedulesScreen> createState() => _SchedulesScreenState();
}

class _SchedulesScreenState extends State<SchedulesScreen> {
  final _loaded = GlobalKey<_LoadedState<List<Schedule>>>();
  bool _busy = false;

  DateTime _now() => (widget.now ?? DateTime.now)();

  Future<void> _reload() async => _loaded.currentState?._load();

  Future<void> _run(Future<String?> Function(ConciergeApi api) action) async {
    if (_busy) return;
    final api = ApiScope.of(context);
    setState(() => _busy = true);
    try {
      final done = await action(api);
      if (mounted && done != null) _say(context, done, key: const Key('schedule-done'));
    } on ApiException catch (e) {
      if (mounted) _say(context, e.message, key: const Key('schedule-error'));
    } finally {
      if (mounted) setState(() => _busy = false);
      await _reload();
    }
  }

  Future<void> _new() async {
    final api = ApiScope.of(context);
    List<BusinessAccountSummary> accounts = const [];
    try {
      accounts = [
        for (final a in await api.myBusinessAccounts())
          if (a.usable) a,
      ];
    } on ApiException {
      // Billed personally; the Account tab shows the failure.
    }
    if (!mounted) return;
    final booked = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => ScheduleFormScreen(
          accounts: accounts,
          now: widget.now,
          pickTime: widget.pickTime,
          pickDate: widget.pickDate,
        ),
      ),
    );
    if (booked == null || !mounted) return;
    _say(
      context,
      booked == 0
          ? 'Schedule set up. Rides are booked a week ahead.'
          : 'Schedule set up. $booked ${booked == 1 ? 'ride' : 'rides'} booked for the coming week.',
      key: const Key('schedule-done'),
    );
    await _reload();
  }

  Future<void> _status(Schedule s, ScheduleStatus to) async {
    if (to == ScheduleStatus.ended) {
      final ok = await _confirm(
        context,
        'End this schedule',
        'No more rides are booked from it. Rides already booked stay booked; you can cancel each one on its own. '
            'An ended schedule cannot be started again.',
        'End it',
        key: 'confirm-end-schedule',
      );
      if (!ok || !mounted) return;
    }
    await _run((api) async {
      final r = await api.setScheduleStatus(s.id, to);
      final ahead = r.ridesAhead == 0
          ? ''
          : ' ${r.ridesAhead} ${r.ridesAhead == 1 ? 'ride is' : 'rides are'} still booked.';
      return switch (to) {
        ScheduleStatus.active => 'Resumed. ${r.booked} ${r.booked == 1 ? 'ride' : 'rides'} booked.',
        ScheduleStatus.paused => 'Paused.$ahead',
        ScheduleStatus.ended => 'Ended.$ahead',
      };
    });
  }

  /// Prices the trip again; if the customer accepts that price, the skipped rides ahead are tried again.
  Future<void> _reprice(Schedule s) async {
    final api = ApiScope.of(context);
    Minor total;
    setState(() => _busy = true);
    try {
      final q = await api.quote(
        BookingDraft(
          mode: BookingMode.reserve,
          category: s.category,
          pickup: s.pickup,
          dropoff: s.dropoff,
          pickupAt: _now().add(const Duration(days: 2)),
          passengers: s.passengers,
          bags: s.bags,
        ),
      );
      if (!q.bookable) throw ApiException(q.errors.first);
      total = q.total;
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _say(context, e.message, key: const Key('schedule-error'));
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    final ok = await _confirm(
      context,
      'Accept the new price',
      'Each ride is now ${formatCad(total)} (it was ${formatCad(s.agreedTotal)}). Rides skipped for the price are '
          'booked again at this price.',
      'Accept ${formatCad(total)}',
      key: 'confirm-reprice',
    );
    if (!ok || !mounted) return;
    await _run((api) async {
      final n = await api.repriceSchedule(s.id, total);
      return 'New price accepted. $n ${n == 1 ? 'ride' : 'rides'} booked.';
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Weekly schedules')),
    floatingActionButton: FloatingActionButton.extended(
      key: const Key('new-schedule'),
      onPressed: _busy ? null : _new,
      icon: const Icon(Icons.add),
      label: const Text('New schedule'),
    ),
    body: _Loaded<List<Schedule>>(
      key: _loaded,
      load: (api) => api.mySchedules(),
      builder: (context, list, reload) => RefreshIndicator(
        onRefresh: reload,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 96),
          children: [
            const Text(
              'The same trip on the same days each week: each ride is booked a week ahead at the price you agreed. '
              'If the price goes up, the ride is not booked until you accept it.',
              style: TextStyle(color: Palette.muted),
            ),
            const SizedBox(height: 16),
            if (list.isEmpty) const Text('No schedules yet.', key: Key('no-schedules')),
            for (final s in list) _ScheduleCard(schedule: s, busy: _busy, onStatus: _status, onReprice: _reprice),
          ],
        ),
      ),
    ),
  );
}

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({required this.schedule, required this.busy, required this.onStatus, required this.onReprice});
  final Schedule schedule;
  final bool busy;
  final void Function(Schedule, ScheduleStatus) onStatus;
  final void Function(Schedule) onReprice;

  @override
  Widget build(BuildContext context) {
    final s = schedule;
    final ended = s.status == ScheduleStatus.ended;
    return Card(
      key: Key('schedule-${s.id}'),
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(s.route, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                ),
                Text(
                  s.status.label,
                  key: Key('schedule-status-${s.id}'),
                  style: const TextStyle(color: Palette.muted),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text('${s.when} · ${s.category.label}'),
            Text(
              '${s.dates} · ${formatCad(s.agreedTotal)} a ride · ${s.payment}',
              style: const TextStyle(color: Palette.muted),
            ),
            if (s.occurrences.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final o in s.occurrences)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    '${TorontoTime.format(o.pickupAt)}: '
                    '${o.booked ? (o.rideStatus?.label ?? 'Booked') : 'Not booked. ${o.note ?? ''}'.trim()}',
                    style: TextStyle(fontSize: 13, color: o.booked ? null : Palette.danger),
                  ),
                ),
            ],
            if (!ended) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (s.needsReprice)
                    FilledButton(
                      key: Key('reprice-${s.id}'),
                      style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                      onPressed: busy ? null : () => onReprice(s),
                      child: const Text('See the new price'),
                    ),
                  if (s.status == ScheduleStatus.active)
                    OutlinedButton(
                      key: Key('pause-${s.id}'),
                      onPressed: busy ? null : () => onStatus(s, ScheduleStatus.paused),
                      child: const Text('Pause'),
                    )
                  else
                    FilledButton(
                      key: Key('resume-${s.id}'),
                      style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                      onPressed: busy ? null : () => onStatus(s, ScheduleStatus.active),
                      child: const Text('Resume'),
                    ),
                  OutlinedButton(
                    key: Key('end-${s.id}'),
                    onPressed: busy ? null : () => onStatus(s, ScheduleStatus.ended),
                    child: const Text('End'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A new weekly schedule: the trip, the days and time, when it runs, how it is paid; then its price per ride.
class ScheduleFormScreen extends StatefulWidget {
  const ScheduleFormScreen({super.key, this.accounts = const [], this.now, this.pickTime, this.pickDate});
  final List<BusinessAccountSummary> accounts;
  final DateTime Function()? now;
  final TimePick? pickTime;
  final DatePick? pickDate;
  @override
  State<ScheduleFormScreen> createState() => _ScheduleFormScreenState();
}

class _ScheduleFormScreenState extends State<ScheduleFormScreen> {
  final _draft = ScheduleDraft();
  Quote? _quote;

  /// One key per attempt: kept across retries of the same schedule, replaced whenever it changes.
  String _key = const Uuid().v4();
  bool _busy = false;
  List<String> _problems = const [];
  String? _error;

  DateTime _now() => (widget.now ?? DateTime.now)();
  DateTime get _today => TorontoTime.today(_now());

  void _change(void Function() f) => setState(() {
    f();
    _quote = null;
    _problems = const [];
    _error = null;
    _key = const Uuid().v4();
  });

  Future<void> _pickTime() async {
    final t = await (widget.pickTime ?? _phoneTime)(context);
    if (t != null) {
      _change(() {
        _draft.hour = t.hour;
        _draft.minute = t.minute;
      });
    }
  }

  Future<void> _pickDate(bool start) async {
    final first = start ? _today : (_draft.startsOn ?? _today);
    final d = await (widget.pickDate ?? _phoneDate)(
      context,
      start ? 'First day (Toronto)' : 'Last day (Toronto)',
      first,
      first.add(Duration(days: start ? 180 : 366)),
    );
    if (d != null) {
      _change(() {
        if (start) {
          _draft.startsOn = d;
          if (_draft.endsOn != null && _draft.endsOn!.isBefore(d)) _draft.endsOn = null;
        } else {
          _draft.endsOn = d;
        }
      });
    }
  }

  Future<void> _price() async {
    if (_busy) return;
    final problems = scheduleProblems(_draft, _today);
    if (problems.isNotEmpty) return setState(() => _problems = problems);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final q = await ApiScope.of(context).quote(_draft.quoteDraft(_now()));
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

  Future<void> _save() async {
    final q = _quote;
    if (_busy || q == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ApiScope.of(context).saveSchedule(_draft, _key, q.total);
      if (mounted) Navigator.of(context).pop(r.booked);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        if (e.message.startsWith('The price has changed')) _quote = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _place(String key, String label, Place? place, void Function(Place) set) => Card(
    child: ListTile(
      key: Key(key),
      leading: Icon(key == 'pickup' ? Icons.trip_origin : Icons.place_outlined),
      title: Text(place?.label ?? label, style: TextStyle(color: place == null ? Palette.muted : null)),
      subtitle: place == null ? null : Text(place.address, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        final p = await pickPlace(context, label);
        if (p != null) _change(() => set(p));
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final d = _draft;
    return Scaffold(
      appBar: AppBar(title: const Text('New weekly schedule')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          _place('pickup', 'Pickup', d.pickup, (p) => d.pickup = p),
          const SizedBox(height: 10),
          _place('dropoff', 'Destination', d.dropoff, (p) => d.dropoff = p),
          const SizedBox(height: 14),
          DropdownButtonFormField<Category>(
            key: const Key('s-category'),
            isExpanded: true,
            initialValue: d.category,
            decoration: const InputDecoration(labelText: 'Car'),
            items: [
              for (final c in Category.values)
                DropdownMenuItem(value: c, child: Text('${c.label} · up to ${c.seats} passengers')),
            ],
            onChanged: (c) => _change(() {
              d.category = c ?? d.category;
              if (d.passengers > d.category.seats) d.passengers = d.category.seats;
              if (d.bags > d.category.bags) d.bags = d.category.bags;
            }),
          ),
          _Count(
            label: 'Passengers',
            value: d.passengers,
            min: 1,
            max: d.category.seats,
            onChanged: (v) => _change(() => d.passengers = v),
          ),
          _Count(
            label: 'Bags',
            value: d.bags,
            min: 0,
            max: d.category.bags,
            onChanged: (v) => _change(() => d.bags = v),
          ),
          const SizedBox(height: 12),
          const Eyebrow('Days'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var i = 1; i <= 7; i++)
                FilterChip(
                  key: Key('day-$i'),
                  label: Text(weekdaysText([i])),
                  selected: d.weekdays.contains(i),
                  onSelected: (on) => _change(() => on ? d.weekdays.add(i) : d.weekdays.remove(i)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              key: const Key('s-time'),
              leading: const Icon(Icons.schedule),
              title: Text(d.hour == null ? 'Choose the pickup time' : 'Pickup at ${clockText(d.hour!, d.minute)}'),
              subtitle: const Text('Toronto time'),
              onTap: _pickTime,
            ),
          ),
          Card(
            child: ListTile(
              key: const Key('s-start'),
              leading: const Icon(Icons.event_outlined),
              title: Text(d.startsOn == null ? 'Choose the first day' : 'Starts ${shortDate(d.startsOn!)}'),
              onTap: () => _pickDate(true),
            ),
          ),
          Card(
            child: ListTile(
              key: const Key('s-end'),
              leading: const Icon(Icons.event_busy_outlined),
              title: Text(d.endsOn == null ? 'No end date (optional)' : 'Ends ${shortDate(d.endsOn!)}'),
              trailing: d.endsOn == null
                  ? null
                  : IconButton(
                      key: const Key('s-end-clear'),
                      tooltip: 'No end date',
                      icon: const Icon(Icons.close),
                      onPressed: () => _change(() => d.endsOn = null),
                    ),
              onTap: () => _pickDate(false),
            ),
          ),
          if (widget.accounts.isNotEmpty) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              key: const Key('s-bill-to'),
              isExpanded: true,
              initialValue: d.businessAccountId,
              decoration: const InputDecoration(labelText: 'Bill to'),
              items: [
                const DropdownMenuItem(value: null, child: Text('Me')),
                for (final a in widget.accounts) DropdownMenuItem(value: a.id, child: Text(a.name)),
              ],
              onChanged: (v) => _change(() {
                d.businessAccountId = v;
                if (v != null) d.useCredit = false;
              }),
            ),
          ],
          if (d.businessAccountId == null)
            SwitchListTile(
              key: const Key('s-credit'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Use wallet credit first'),
              subtitle: const Text('Each ride uses what your wallet holds when it is booked'),
              value: d.useCredit,
              onChanged: (v) => _change(() => d.useCredit = v),
            ),
          const SizedBox(height: 16),
          for (final p in _problems)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(p, style: const TextStyle(color: Palette.danger)),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                _error!,
                key: const Key('schedule-form-error'),
                style: const TextStyle(color: Palette.danger),
              ),
            ),
          if (_quote == null)
            FilledButton(
              key: const Key('s-price'),
              onPressed: _busy ? null : _price,
              child: Text(_busy ? 'Pricing…' : 'See the price per ride'),
            )
          else
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${d.weekdays.isEmpty ? '' : weekdaysText([...d.weekdays])} at '
                      '${clockText(d.hour ?? 0, d.minute)}',
                      style: const TextStyle(color: Palette.muted),
                    ),
                    const SizedBox(height: 10),
                    PriceLines(lines: _quote!.lines, total: _quote!.total, totalLabel: 'Each ride'),
                    const SizedBox(height: 12),
                    const Text(
                      'Each ride is booked a week ahead at this price. If the price goes up, that ride is not booked '
                      'until you accept the new price. You can pause or end the schedule at any time.',
                      style: TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    const StandInNote(
                      'Payment is not connected yet: booking records the price and nothing is charged.',
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      key: const Key('s-save'),
                      onPressed: _busy ? null : _save,
                      child: Text(_busy ? 'Setting up…' : 'Set up · ${formatCad(_quote!.total)} a ride'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });
  final String label;
  final int value, min, max;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(
        key: Key('s-$label-minus'),
        onPressed: value > min ? () => onChanged(value - 1) : null,
        icon: const Icon(Icons.remove_circle_outline),
      ),
      SizedBox(
        width: 28,
        child: Text('$value', key: Key('s-$label-value'), textAlign: TextAlign.center),
      ),
      IconButton(
        key: Key('s-$label-plus'),
        onPressed: value < max ? () => onChanged(value + 1) : null,
        icon: const Icon(Icons.add_circle_outline),
      ),
    ],
  );
}
