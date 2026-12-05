import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'partners_page.dart';

/// Plans and wallets: months waiting for payment (mark paid with a reference, or void with a reason), the plans
/// offered (a change applies to months that start afterwards), and a customer's wallet, with goodwill credit.
/// The database checks every move again.
class WalletPage extends StatefulWidget {
  const WalletPage({super.key});
  @override
  State<WalletPage> createState() => _WalletPageState();
}

class _WalletPageState extends State<WalletPage> {
  bool _dueOnly = true;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Plans and wallets')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            const Expanded(child: Eyebrow('Plan months')),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Waiting for payment', key: Key('months-due'))),
                ButtonSegment(value: false, label: Text('All', key: Key('months-all'))),
              ],
              selected: {_dueOnly},
              onSelectionChanged: (s) => setState(() => _dueOnly = s.first),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const StandInNote(
          'Payment is not connected yet: a month is paid by transfer or cheque and recorded here. Its credit reaches '
          'the customer\'s wallet only when it is marked paid.',
        ),
        const SizedBox(height: 8),
        Loader<List<PlanPeriod>>(
          key: ValueKey(_dueOnly),
          load: (api) => api.adminPlanPeriods(dueOnly: _dueOnly),
          builder: (context, list, reload) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (list.isEmpty)
                Text(
                  _dueOnly ? 'No months are waiting for payment.' : 'No plan months yet.',
                  key: const Key('no-months'),
                ),
              for (final p in list) PeriodCard(period: p, reload: reload),
            ],
          ),
        ),
        const SizedBox(height: 28),
        const PlansSection(),
        const SizedBox(height: 28),
        const CustomerWalletSection(),
      ],
    ),
  );
}

class PeriodCard extends StatelessWidget {
  const PeriodCard({super.key, required this.period, required this.reload});
  final PlanPeriod period;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final p = period;
    final api = ApiScope.of(context);
    final who = [p.customerName, p.customerEmail].whereType<String>().join(' · ');
    return Card(
      key: Key('month-${p.id}'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${who.isEmpty ? 'A customer' : who} · ${p.planName ?? 'Plan'}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    '${p.range} · ${formatCad(p.total)} (${formatCad(p.price)} + ${formatCad(p.tax)} tax) · '
                    'gives ${formatCad(p.credit)} credit',
                  ),
                  Text(
                    [
                      p.status.label,
                      if (p.paidReference != null) 'ref. ${p.paidReference}',
                      if (p.voidReason != null) p.voidReason!,
                      if (p.subscriptionStatus == 'cancelled') 'plan ended',
                    ].join(' · '),
                    key: Key('month-status-${p.id}'),
                    style: const TextStyle(color: Palette.muted),
                  ),
                ],
              ),
            ),
            if (p.status == PeriodStatus.due) ...[
              OutlinedButton(
                key: Key('void-month-${p.id}'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
                onPressed: () async {
                  final why = await askWhy(
                    context,
                    'Void ${p.range}',
                    'Void',
                    label: 'Why it is void (nothing is owed)',
                  );
                  if (why == null || !context.mounted) return;
                  await runAction(context, () async {
                    await api.adminVoidPeriod(p.id, why);
                    await reload();
                  }, done: 'Voided.');
                },
                child: const Text('Void'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: Key('paid-month-${p.id}'),
                style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                onPressed: () async {
                  final ref = await askWhy(
                    context,
                    'Paid: ${formatCad(p.total)} for ${p.range}',
                    'Mark paid',
                    label: 'Payment reference (transfer, cheque or receipt number)',
                  );
                  if (ref == null || !context.mounted) return;
                  await runAction(context, () async {
                    await api.adminMarkPeriodPaid(p.id, ref);
                    await reload();
                  }, done: 'Marked paid. ${formatCad(p.credit)} of credit is in their wallet.');
                },
                child: const Text('Mark paid'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class PlansSection extends StatelessWidget {
  const PlansSection({super.key});

  Future<void> _edit(BuildContext context, Future<void> Function() reload, [PlanOffer? plan]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => PlanEditor(plan: plan),
    );
    if (saved == true) await reload();
  }

  @override
  Widget build(BuildContext context) => Loader<List<PlanOffer>>(
    load: (api) => api.adminPlans(),
    builder: (context, plans, reload) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: Eyebrow('Plans')),
            OutlinedButton.icon(
              key: const Key('new-plan'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
              onPressed: () => _edit(context, reload),
              icon: const Icon(Icons.add),
              label: const Text('New plan'),
            ),
          ],
        ),
        if (plans.isEmpty) const Text('No plans yet. Customers see the plans that are offered.'),
        for (final p in plans)
          Card(
            child: ListTile(
              key: Key('plan-${p.id}'),
              title: Text('${p.name}${p.active ? '' : ' (not offered)'}'),
              subtitle: Text(
                '${p.priceText} · ${p.summary} · ${p.subscribers ?? 0} '
                '${p.subscribers == 1 ? 'person' : 'people'} on it',
              ),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () => _edit(context, reload, p),
            ),
          ),
      ],
    ),
  );
}

/// A new plan, or a change to one. A change applies to months that start afterwards.
class PlanEditor extends StatefulWidget {
  const PlanEditor({super.key, this.plan});
  final PlanOffer? plan;
  @override
  State<PlanEditor> createState() => _PlanEditorState();
}

class _PlanEditorState extends State<PlanEditor> {
  late final _name = TextEditingController(text: widget.plan?.name ?? '');
  late final _description = TextEditingController(text: widget.plan?.description ?? '');
  late final _price = TextEditingController(text: _money(widget.plan?.price));
  late final _credit = TextEditingController(text: _money(widget.plan?.credit));
  late final _days = TextEditingController(text: '${widget.plan?.creditValidDays ?? 60}');
  late final _multiplier = TextEditingController(text: '${widget.plan?.pointsMultiplier ?? 1}');
  late bool _active = widget.plan?.active ?? true;
  String? _error;
  bool _busy = false;

  static String _money(Minor? m) => m == null ? '' : formatCad(m).replaceFirst('CA\$', '').replaceAll(',', '');

  @override
  void dispose() {
    for (final c in [_name, _description, _price, _credit, _days, _multiplier]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final problem = planFormProblem(
      name: _name.text,
      description: _description.text,
      price: _price.text,
      credit: _credit.text,
      days: _days.text,
      multiplier: _multiplier.text,
    );
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ApiScope.of(context).adminSavePlan(
        deskPlanJson(
          id: widget.plan?.id,
          name: _name.text,
          description: _description.text,
          price: parseMinor(_price.text)!,
          credit: parseMinor(_credit.text)!,
          days: int.parse(_days.text.trim()),
          multiplier: int.parse(_multiplier.text.trim()),
          active: _active,
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(String key, String label, TextEditingController c, {int lines = 1}) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextField(
      key: Key(key),
      controller: c,
      maxLines: lines,
      decoration: InputDecoration(labelText: label),
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.plan == null ? 'New plan' : 'Change ${widget.plan!.name}'),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.plan != null)
              const Text(
                'A change applies to months that start afterwards; months already started keep their price and credit.',
                style: TextStyle(color: Palette.muted),
              ),
            _field('plan-name', 'Name', _name),
            _field('plan-description', 'What customers read (optional)', _description, lines: 2),
            _field('plan-price', 'Price a month, before tax (CA\$)', _price),
            _field('plan-credit', 'Credit a month (CA\$)', _credit),
            _field('plan-days', 'Each month\'s credit lasts (days)', _days),
            _field('plan-multiplier', 'Points multiplier while paid (1 to 5)', _multiplier),
            SwitchListTile(
              key: const Key('plan-active'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Offered to customers'),
              subtitle: const Text('People already on it keep it either way'),
              value: _active,
              onChanged: (v) => setState(() => _active = v),
            ),
            if (_error != null)
              Text(
                _error!,
                key: const Key('plan-error'),
                style: const TextStyle(color: Palette.danger),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(
        key: const Key('save-plan'),
        onPressed: _busy ? null : _save,
        child: Text(_busy ? 'Saving…' : 'Save'),
      ),
    ],
  );
}

/// Finds a customer by email and shows their wallet, with goodwill credit from the desk.
class CustomerWalletSection extends StatefulWidget {
  const CustomerWalletSection({super.key});
  @override
  State<CustomerWalletSection> createState() => _CustomerWalletSectionState();
}

class _CustomerWalletSectionState extends State<CustomerWalletSection> {
  final _email = TextEditingController();
  Person? _person;
  Wallet? _wallet;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    if (_busy) return;
    final api = ApiScope.of(context);
    setState(() {
      _busy = true;
      _error = null;
      _person = null;
      _wallet = null;
    });
    try {
      final p = await api.findPerson(_email.text.trim());
      if (p == null) throw const ApiException('Nobody has signed up with that email yet.');
      final w = await api.adminWallet(p.id);
      if (mounted) {
        setState(() {
          _person = p;
          _wallet = w;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _give() async {
    final p = _person;
    if (p == null) return;
    final api = ApiScope.of(context);
    final given = await showDialog<bool>(
      context: context,
      builder: (_) => GrantCreditDialog(person: p),
    );
    if (given != true || !mounted) return;
    await runAction(context, () async {
      final w = await api.adminWallet(p.id);
      if (mounted) setState(() => _wallet = w);
    }, done: 'Credit given.');
  }

  @override
  Widget build(BuildContext context) {
    final w = _wallet, p = _person;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Eyebrow('A customer\'s wallet'),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('wallet-email'),
                controller: _email,
                decoration: const InputDecoration(labelText: 'Their email'),
                onSubmitted: (_) => _find(),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              key: const Key('find-wallet'),
              style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
              onPressed: _busy ? null : _find,
              child: const Text('Find'),
            ),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              key: const Key('wallet-find-error'),
              style: const TextStyle(color: Palette.danger),
            ),
          ),
        if (w != null && p != null)
          Card(
            key: const Key('their-wallet'),
            margin: const EdgeInsets.only(top: 12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${p.name ?? 'No name given'} · ${formatCad(w.credit)} credit · ${formatPoints(w.points)}',
                          key: const Key('their-balance'),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      FilledButton(
                        key: const Key('give-credit'),
                        style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                        onPressed: _give,
                        child: const Text('Give credit'),
                      ),
                    ],
                  ),
                  if (w.plan != null) Text('${w.plan!.plan.name}: ${w.plan!.statusText}'),
                  for (final l in w.credits)
                    Text(
                      '${l.label}: ${formatCad(l.remaining)} of ${formatCad(l.amount)}'
                      '${l.expiresAt == null ? '' : ' · expires ${TorontoTime.format(l.expiresAt!)}'}',
                      style: const TextStyle(color: Palette.muted),
                    ),
                  if (w.activity.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    for (final a in w.activity.take(10))
                      Text(
                        '${TorontoTime.format(a.at)} · ${a.label} · ${a.amountText}',
                        style: const TextStyle(fontSize: 13),
                      ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Goodwill credit: an amount, what it is for (the customer reads it), and how long it lasts.
class GrantCreditDialog extends StatefulWidget {
  const GrantCreditDialog({super.key, required this.person});
  final Person person;
  @override
  State<GrantCreditDialog> createState() => _GrantCreditDialogState();
}

class _GrantCreditDialogState extends State<GrantCreditDialog> {
  final _amount = TextEditingController(), _note = TextEditingController(), _days = TextEditingController(text: '365');
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _days.dispose();
    super.dispose();
  }

  Future<void> _give() async {
    if (_busy) return;
    final problem = grantCreditProblem(_amount.text, _note.text, _days.text);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ApiScope.of(context).adminGrantCredit(
        widget.person.id,
        parseMinor(_amount.text)!,
        _note.text.trim(),
        validDays: int.parse(_days.text.trim()),
      );
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Credit for ${widget.person.name ?? 'this customer'}'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('credit-amount'),
            controller: _amount,
            decoration: const InputDecoration(labelText: 'Amount (CA\$)'),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('credit-note'),
            controller: _note,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'What it is for (the customer sees this)'),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('credit-days'),
            controller: _days,
            decoration: const InputDecoration(labelText: 'Lasts (days)'),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _error!,
                key: const Key('credit-error'),
                style: const TextStyle(color: Palette.danger),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(key: const Key('confirm-credit'), onPressed: _busy ? null : _give, child: const Text('Give credit')),
    ],
  );
}
