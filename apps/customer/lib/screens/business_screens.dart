import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// The business accounts this person belongs to, on the Account tab.
class BusinessSection extends StatefulWidget {
  const BusinessSection({super.key});
  @override
  State<BusinessSection> createState() => _BusinessSectionState();
}

class _BusinessSectionState extends State<BusinessSection> {
  List<BusinessAccountSummary>? _accounts;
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
      final a = await ApiScope.of(context).myBusinessAccounts();
      if (mounted) {
        setState(() {
          _accounts = a;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _accounts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Eyebrow('Business'),
        if (list == null)
          _error != null ? ErrorPanel(_error!, onRetry: _load) : const LinearProgressIndicator()
        else ...[
          if (list.isEmpty)
            const Text(
              'Bill rides to your company and get one invoice a month.',
              style: TextStyle(color: Palette.muted),
            ),
          for (final a in list)
            Card(
              child: ListTile(
                key: Key('account-${a.id}'),
                title: Text(a.name),
                subtitle: Text(
                  '${a.status.label} · ${a.isAdmin ? 'admin' : 'booker'}'
                  '${a.status == AccountStatus.suspended && a.note != null ? ' · ${a.note}' : ''}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.of(
                    context,
                  ).push(MaterialPageRoute<void>(builder: (_) => BusinessAccountScreen(accountId: a.id)));
                  _load();
                },
              ),
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('open-business'),
            icon: const Icon(Icons.business_outlined),
            label: Text(
              list.any((a) => a.status == AccountStatus.pending && a.isAdmin)
                  ? 'Change your application'
                  : 'Open a business account',
            ),
            onPressed: () async {
              final sent = await Navigator.of(
                context,
              ).push<bool>(MaterialPageRoute(builder: (_) => const BusinessApplyScreen()));
              if (sent == true) _load();
            },
          ),
        ],
      ],
    );
  }
}

class BusinessApplyScreen extends StatefulWidget {
  const BusinessApplyScreen({super.key});
  @override
  State<BusinessApplyScreen> createState() => _BusinessApplyScreenState();
}

class _BusinessApplyScreenState extends State<BusinessApplyScreen> {
  final _name = TextEditingController(), _email = TextEditingController(), _tax = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _tax.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    final problem = businessApplicationProblem(_name.text, _email.text, _tax.text);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ApiScope.of(context).applyBusiness(_name.text, _email.text, _tax.text);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Business account')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        const Text(
          'Your team books on the account; the desk sends one invoice for the period. The desk reviews each '
          'account before it can be used.',
          style: TextStyle(color: Palette.muted),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('b-name'),
          controller: _name,
          maxLength: 120,
          decoration: const InputDecoration(labelText: 'Company name'),
        ),
        TextField(
          key: const Key('b-email'),
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Email invoices go to'),
        ),
        TextField(
          key: const Key('b-tax'),
          controller: _tax,
          maxLength: 30,
          decoration: const InputDecoration(labelText: 'HST number (optional)'),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _error!,
              key: const Key('b-error'),
              style: const TextStyle(color: Palette.danger),
            ),
          ),
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('b-send'),
          onPressed: _busy ? null : _send,
          child: Text(_busy ? 'Sending…' : 'Send to the desk'),
        ),
      ],
    ),
  );
}

/// One account: its people (admins manage them), rides on it, and invoices (admins).
class BusinessAccountScreen extends StatefulWidget {
  const BusinessAccountScreen({super.key, required this.accountId});
  final String accountId;
  @override
  State<BusinessAccountScreen> createState() => _BusinessAccountScreenState();
}

class _BusinessAccountScreenState extends State<BusinessAccountScreen> {
  BusinessOverview? _o;
  Object? _error;
  String? _notice;
  bool _busy = false;

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_o == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final o = await _api.businessOverview(widget.accountId);
      if (mounted) {
        setState(() {
          _o = o;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<String?> Function() call) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final done = await call();
      if (mounted) setState(() => _notice = done);
    } on ApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
      await _load();
    }
  }

  Future<void> _add() async {
    final email = TextEditingController();
    var admin = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Add someone'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'They need a CONCIERGE account first. Bookers book on the account; admins also manage people '
                'and see invoices.',
              ),
              TextField(
                key: const Key('member-email'),
                controller: email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Their email'),
              ),
              SwitchListTile(
                key: const Key('member-admin'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Admin'),
                value: admin,
                onChanged: (v) => set(() => admin = v),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(
              key: const Key('confirm-member'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || email.text.trim().isEmpty) return;
    await _run(
      () async => switch (await _api.addBusinessMember(widget.accountId, email.text, admin)) {
        'added' => 'Added.',
        'changed' => 'Role changed.',
        _ => 'They already have that role.',
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final o = _o;
    if (o == null) {
      return Scaffold(
        appBar: AppBar(),
        body: _error != null ? ErrorPanel(_error!, onRetry: _load) : const Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(o.name)),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Text(
              '${o.status.label} · invoices to ${o.billingEmail} · ${o.termsDays} days to pay',
              style: const TextStyle(color: Palette.muted),
            ),
            if (o.status == AccountStatus.suspended)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Rides cannot be billed to this account right now${o.note == null ? '' : ': ${o.note}'}.',
                  style: const TextStyle(color: Palette.danger),
                ),
              ),
            if (o.status == AccountStatus.pending)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('The desk is reviewing this account. People can be added once it is active.'),
              ),
            if (_notice != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  _notice!,
                  key: const Key('b-notice'),
                  style: const TextStyle(color: Palette.gold),
                ),
              ),
            if (o.isAdmin) ...[
              const SizedBox(height: 20),
              const Eyebrow('People'),
              for (final m in o.members)
                ListTile(
                  key: Key('member-${m.userId}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(m.name ?? m.email),
                  subtitle: Text('${m.email} · ${m.isAdmin ? 'admin' : 'booker'}'),
                  trailing: TextButton(
                    key: Key('remove-${m.userId}'),
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                            await _api.removeBusinessMember(o.id, m.userId);
                            return m.isMe ? 'You left the account.' : 'Removed.';
                          }),
                    child: Text(m.isMe ? 'Leave' : 'Remove'),
                  ),
                ),
              if (o.status == AccountStatus.active)
                OutlinedButton.icon(
                  key: const Key('add-member'),
                  onPressed: _busy ? null : _add,
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('Add someone'),
                ),
            ],
            const SizedBox(height: 20),
            Eyebrow(o.isAdmin ? 'Rides on the account' : 'Your rides on the account'),
            if (o.rides.isEmpty) const Text('None yet.', style: TextStyle(color: Palette.muted)),
            for (final r in o.rides)
              ListTile(
                key: Key('account-ride-${r.ride.id}'),
                contentPadding: EdgeInsets.zero,
                title: Text(r.ride.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  '${TorontoTime.format(r.ride.pickupAt)} · ${r.bookedBy ?? ''} · ${r.ride.status.label}'
                  '${r.invoiced ? ' · invoiced' : ''}',
                ),
                trailing: Text(formatCad(r.ride.amountDue)),
              ),
            if (o.isAdmin) ...[
              const SizedBox(height: 20),
              const Eyebrow('Invoices'),
              if (o.invoices.isEmpty) const Text('No invoices yet.', style: TextStyle(color: Palette.muted)),
              for (final i in o.invoices) InvoiceTile(invoice: i),
            ],
          ],
        ),
      ),
    );
  }
}
