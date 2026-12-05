import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'partners_page.dart';

/// Asks for the last day an invoice covers (a Toronto date, not in the future). Null when cancelled.
typedef InvoiceDatePicker = Future<DateTime?> Function(BuildContext context, DateTime today);

Future<DateTime?> pickInvoiceEnd(BuildContext context, DateTime today) => showDatePicker(
  context: context,
  firstDate: DateTime(today.year - 2),
  lastDate: today,
  initialDate: today,
  helpText: 'Invoice everything up to (Toronto date)',
);

/// Business accounts: applications to approve, accounts to suspend or reactivate, what has not been invoiced yet,
/// and the invoices (mark paid with a reference, or void with a reason). The database checks every move again.
class BusinessPage extends StatelessWidget {
  const BusinessPage({super.key, this.now, this.pickDate = pickInvoiceEnd});
  final DateTime Function()? now;
  final InvoiceDatePicker pickDate;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Business accounts')),
    body: Loader<List<DeskAccount>>(
      load: (api) => api.adminBusinessAccounts(),
      builder: (context, list, reload) => RefreshIndicator(
        onRefresh: reload,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (list.isEmpty) const Text('No business accounts yet.'),
            for (final (status, heading) in [
              (AccountStatus.pending, 'Waiting for approval'),
              (AccountStatus.active, 'Active'),
              (AccountStatus.suspended, 'Suspended'),
              (AccountStatus.rejected, 'Not approved'),
            ])
              if (list.any((a) => a.status == status)) ...[
                Eyebrow(heading),
                for (final a in list)
                  if (a.status == status)
                    AccountCard(
                      account: a,
                      reload: reload,
                      today: TorontoTime.today((now ?? DateTime.now)()),
                      pickDate: pickDate,
                    ),
                const SizedBox(height: 12),
              ],
          ],
        ),
      ),
    ),
  );
}

/// The terms an approved account pays within. Null when cancelled.
Future<int?> askTerms(BuildContext context, String name) => showDialog<int>(
  context: context,
  builder: (c) {
    final days = TextEditingController(text: '30');
    String? problem;
    return StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text('Approve $name'),
        content: SizedBox(
          width: 380,
          child: TextField(
            key: const Key('terms-days'),
            controller: days,
            autofocus: true,
            decoration: InputDecoration(labelText: 'Pays invoices within (days)', errorText: problem),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(
            key: const Key('confirm-approve'),
            onPressed: () {
              final d = int.tryParse(days.text.trim());
              if (d == null || d < 0 || d > 90) return set(() => problem = 'Payment terms: 0 to 90 days.');
              Navigator.pop(c, d);
            },
            child: const Text('Approve'),
          ),
        ],
      ),
    );
  },
);

class AccountCard extends StatelessWidget {
  const AccountCard({
    super.key,
    required this.account,
    required this.reload,
    required this.today,
    required this.pickDate,
  });
  final DeskAccount account;
  final Future<void> Function() reload;
  final DateTime today;
  final InvoiceDatePicker pickDate;

  Future<void> _status(BuildContext context, AccountStatus to) async {
    final api = ApiScope.of(context);
    int? terms;
    String? note;
    if (to == AccountStatus.active && account.status == AccountStatus.pending) {
      terms = await askTerms(context, account.name);
      if (terms == null) return;
    }
    if (to == AccountStatus.rejected || to == AccountStatus.suspended) {
      if (!context.mounted) return;
      note = await askWhy(
        context,
        to == AccountStatus.rejected ? 'Not approved: ${account.name}' : 'Suspend ${account.name}',
        to == AccountStatus.rejected ? 'Reject' : 'Suspend',
        label: 'Why (the applicant or the account\'s admins see this)',
      );
      if (note == null) return;
    }
    if (!context.mounted) return;
    await runAction(
      context,
      () async {
        await api.adminSetBusinessStatus(account.id, to.db, note: note, termsDays: terms);
        await reload();
      },
      done: switch (to) {
        AccountStatus.active => account.status == AccountStatus.pending ? 'Approved.' : 'Reactivated.',
        AccountStatus.rejected => 'Not approved.',
        _ => 'Suspended.',
      },
    );
  }

  Future<void> _issue(BuildContext context) async {
    final api = ApiScope.of(context);
    final m = ScaffoldMessenger.of(context);
    final end = await pickDate(context, today);
    if (end == null || !context.mounted) return;
    await runAction(context, () async {
      final number = await api.adminIssueInvoice(account.id, end);
      m
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Invoice $number issued.', key: const Key('issued'))));
      await reload();
    });
  }

  List<Widget> _invoiceActions(BuildContext context, Invoice i) {
    if (i.status != 'issued') return const [];
    final api = ApiScope.of(context);
    return [
      OutlinedButton(
        key: Key('void-${i.id}'),
        onPressed: () async {
          final why = await askWhy(
            context,
            'Void ${i.number}',
            'Void',
            label: 'Why it is void (what it held can be invoiced again)',
          );
          if (why == null || !context.mounted) return;
          await runAction(context, () async {
            await api.adminVoidInvoice(i.id, why);
            await reload();
          }, done: 'Voided.');
        },
        child: const Text('Void'),
      ),
      FilledButton(
        key: Key('paid-${i.id}'),
        style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
        onPressed: () async {
          final ref = await askWhy(
            context,
            'Paid: ${i.number} · ${formatCad(i.total)}',
            'Mark paid',
            label: 'Payment reference (cheque, transfer or receipt number)',
          );
          if (ref == null || !context.mounted) return;
          await runAction(context, () async {
            await api.adminMarkInvoicePaid(i.id, ref);
            await reload();
          }, done: 'Marked paid.');
        },
        child: const Text('Mark paid'),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final a = account;
    final invoiceable = a.status == AccountStatus.active || a.status == AccountStatus.suspended;
    return Card(
      key: Key('account-${a.id}'),
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(a.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                ),
                Text(a.status.label, style: const TextStyle(color: Palette.muted)),
              ],
            ),
            const SizedBox(height: 4),
            Text(['Invoices to ${a.billingEmail}', if (a.taxNumber != null) 'Tax number ${a.taxNumber}'].join(' · ')),
            if (a.applicantName != null || a.applicantEmail != null)
              Text(
                'Applied by ${[a.applicantName, a.applicantEmail].whereType<String>().join(' · ')}',
                style: const TextStyle(color: Palette.muted),
              ),
            Text(
              '${a.members} ${a.members == 1 ? 'person' : 'people'} · pays within ${a.termsDays} days',
              style: const TextStyle(color: Palette.muted),
            ),
            if (a.note != null) Text('Note: ${a.note}', key: Key('account-note-${a.id}')),
            if (invoiceable) ...[
              const Divider(height: 24),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      a.uninvoicedCount == 0
                          ? 'Nothing waiting to be invoiced.'
                          : 'Not invoiced yet: ${a.uninvoicedCount} ${a.uninvoicedCount == 1 ? 'item' : 'items'}, '
                                '${formatCad(a.uninvoiced)}',
                      key: Key('uninvoiced-${a.id}'),
                    ),
                  ),
                  FilledButton(
                    key: Key('issue-${a.id}'),
                    style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                    onPressed: a.uninvoicedCount > 0 ? () => _issue(context) : null,
                    child: const Text('Issue an invoice'),
                  ),
                ],
              ),
            ],
            if (a.invoices.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final i in a.invoices) InvoiceTile(invoice: i, actions: _invoiceActions(context, i)),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                if (a.status == AccountStatus.pending) ...[
                  OutlinedButton(
                    key: Key('reject-account-${a.id}'),
                    onPressed: () => _status(context, AccountStatus.rejected),
                    child: const Text('Reject'),
                  ),
                  FilledButton(
                    key: Key('approve-account-${a.id}'),
                    style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                    onPressed: () => _status(context, AccountStatus.active),
                    child: const Text('Approve'),
                  ),
                ],
                if (a.status == AccountStatus.active)
                  OutlinedButton(
                    key: Key('suspend-${a.id}'),
                    onPressed: () => _status(context, AccountStatus.suspended),
                    child: const Text('Suspend'),
                  ),
                if (a.status == AccountStatus.suspended)
                  FilledButton(
                    key: Key('reactivate-${a.id}'),
                    style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                    onPressed: () => _status(context, AccountStatus.active),
                    child: const Text('Reactivate'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
