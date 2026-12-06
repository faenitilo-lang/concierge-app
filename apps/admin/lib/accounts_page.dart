import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// Closing an account for someone who cannot use the app. The database decides (the same rules as in the app: nothing
/// still to come; never a desk account), and the `delete-account` edge function removes the sign-in.
class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key});
  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
  final _email = TextEditingController(), _reason = TextEditingController();
  PersonAccount? _account;
  String? _error;
  bool _busy = false;

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void dispose() {
    _email.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _account = null;
      _reason.clear(); // a reason is for one person only
    });
    try {
      final p = await _api.findPerson(_email.text.trim());
      if (p == null) throw const ApiException('Nobody has signed up with that email.');
      final a = await _api.adminAccount(p.id);
      if (mounted) setState(() => _account = a);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _close(PersonAccount a) async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(a.name == null ? 'Close this account?' : 'Close ${a.name}\'s account?'),
        content: const Text('Their name, phone number and conversation are removed, everything still open is closed, '
            'and they can no longer sign in. Their rides and invoices are kept. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(
            key: const Key('confirm-close'),
            style: FilledButton.styleFrom(backgroundColor: Palette.danger),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Close the account'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final m = ScaffoldMessenger.of(context);
    try {
      final already = await _api.deskCloseAccount(a.id, _reason.text.trim());
      final now = await _api.adminAccount(a.id);
      if (!mounted) return;
      setState(() => _account = now);
      m
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(already ? 'It was already closed.' : 'Closed.')));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = _account;
    return ListView(padding: const EdgeInsets.all(24), children: [
      Text('Close an account', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 8),
      const Text('For someone who cannot use the app. First check it is really them (they wrote from the '
          'account\'s own email address). Anyone who can sign in does it themselves: Close my account, in either app.',
          style: TextStyle(color: Palette.muted)),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(
          child: TextField(
            key: const Key('account-email'),
            controller: _email,
            decoration: const InputDecoration(labelText: 'Their account email'),
            onSubmitted: (_) => _find(),
          ),
        ),
        const SizedBox(width: 12),
        FilledButton(
          key: const Key('find-account'),
          style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
          onPressed: _busy ? null : _find,
          child: const Text('Find'),
        ),
      ]),
      if (_error != null)
        Padding(padding: const EdgeInsets.only(top: 12),
            child: Text(_error!, key: const Key('account-error'), style: const TextStyle(color: Palette.danger))),
      if (a != null) ...[
        const SizedBox(height: 24),
        Text(a.name ?? 'No name kept', key: const Key('account-name'), style: Theme.of(context).textTheme.titleMedium),
        Text('Role: ${a.role}', style: const TextStyle(color: Palette.muted)),
        const SizedBox(height: 12),
        if (a.closed)
          Text('Closed ${TorontoTime.format(a.closedAt!)}.', key: const Key('account-closed'))
        else if (a.role == 'admin')
          const Text('This is a desk account: take the admin role away first.', key: Key('account-admin'))
        else if (a.blockers.isNotEmpty) ...[
          const Text('Finish these first (they are told the same in the app):', key: Key('account-blocked')),
          for (final (i, b) in a.blockers.indexed)
            Padding(padding: const EdgeInsets.only(top: 6, left: 8), child: Text('• $b', key: Key('blocker-$i'))),
        ] else ...[
          TextField(
            key: const Key('close-reason'),
            controller: _reason,
            maxLength: 500,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'Why (kept in the audit log)',
                hintText: 'Asked by email on 6 Dec; identity checked.'),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              key: const Key('close-account'),
              style: FilledButton.styleFrom(minimumSize: const Size(96, 40), backgroundColor: Palette.danger),
              onPressed: _busy ? null : () => _close(a),
              child: const Text('Close this account'),
            ),
          ),
        ],
      ],
    ]);
  }
}
