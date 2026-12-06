import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'partners_page.dart';

/// Things customers left in cars: the open reports, oldest first, with how to reach both people; or every report of
/// the last 90 days. The desk arranges the return and closes the report with a note the customer reads.
class LostPage extends StatefulWidget {
  const LostPage({super.key});
  @override
  State<LostPage> createState() => _LostPageState();
}

class _LostPageState extends State<LostPage> {
  bool _openOnly = true;

  Future<void> _close(BuildContext context, LostItem x, bool returned, Future<void> Function() reload) async {
    final note = await askWhy(context, returned ? 'Returned: ${x.description}' : 'Close: ${x.description}',
        returned ? 'Mark returned' : 'Close', label: 'What happened (the customer reads this)');
    if (note == null || !context.mounted) return;
    final problem = lostCloseProblem(x, returned, note);
    await runAction(context, () async {
      if (problem != null) throw ApiException(problem);
      final already = await ApiScope.of(context).closeLostItem(x.id, returned, note.trim());
      await reload();
      if (already) throw const ApiException('Someone already closed this report.');
    }, done: returned ? 'Marked returned. The customer sees your note.' : 'Closed. The customer sees your note.');
  }

  Widget _card(BuildContext context, LostItem x, Future<void> Function() reload) => Card(
        key: Key('lost-${x.id}'),
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(x.description, style: const TextStyle(fontWeight: FontWeight.w600))),
              Text(x.status.label, key: Key('lost-status-${x.id}'),
                  style: TextStyle(color: x.status == LostStatus.found ? Palette.ok : Palette.muted)),
            ]),
            Text('${x.title} · ${TorontoTime.format(x.pickupAt)} · reported ${TorontoTime.format(x.reportedAt)}',
                style: const TextStyle(color: Palette.muted, fontSize: 13)),
            const SizedBox(height: 6),
            Text(
              'Customer: ${x.customerName ?? 'account closed'}'
              '${x.customerPhone == null ? '' : ' · ${x.customerPhone}'}'
              '${x.customerEmail == null ? '' : ' · ${x.customerEmail}'}',
              key: Key('lost-customer-${x.id}'),
            ),
            Text(
              'Chauffeur: ${x.chauffeurName ?? 'no longer a chauffeur'}'
              '${x.chauffeurPhone == null ? '' : ' · ${x.chauffeurPhone}'}',
              key: Key('lost-chauffeur-${x.id}'),
            ),
            if (x.chauffeurNote != null)
              Padding(padding: const EdgeInsets.only(top: 6),
                  child: Text('The chauffeur: ${x.chauffeurNote}', key: Key('lost-said-${x.id}'))),
            if (x.deskNote != null)
              Padding(padding: const EdgeInsets.only(top: 6),
                  child: Text('Closed ${x.closedAt == null ? '' : TorontoTime.format(x.closedAt!)}: ${x.deskNote}',
                      key: Key('lost-desk-${x.id}'), style: const TextStyle(color: Palette.ok))),
            if (x.open) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (x.status == LostStatus.found)
                  FilledButton(
                    key: Key('returned-${x.id}'),
                    onPressed: () => _close(context, x, true, reload),
                    child: const Text('Mark returned'),
                  ),
                OutlinedButton(
                  key: Key('close-${x.id}'),
                  onPressed: () => _close(context, x, false, reload),
                  child: const Text('Close without return'),
                ),
              ]),
            ],
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Lost property'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Open', key: Key('lost-open'))),
                  ButtonSegment(value: false, label: Text('Last 90 days', key: Key('lost-all'))),
                ],
                selected: {_openOnly},
                onSelectionChanged: (s) => setState(() => _openOnly = s.first),
              ),
            ),
          ],
        ),
        body: Loader<List<LostItem>>(
          key: ValueKey(_openOnly),
          load: (api) => api.adminLostItems(openOnly: _openOnly),
          builder: (context, items, reload) => RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.all(20), children: [
              if (items.isEmpty)
                Text(_openOnly ? 'Nothing open.' : 'Nothing reported in the last 90 days.', key: const Key('no-lost')),
              for (final x in items) _card(context, x, reload),
              const SizedBox(height: 8),
              const Text(
                'A customer reports something for 30 days after the ride; the chauffeur who drove it answers. Neither '
                'sees the other\'s phone or email: the desk puts them in touch. Only something the chauffeur found can '
                'be marked returned.',
                style: TextStyle(color: Palette.muted, fontSize: 12),
              ),
            ]),
          ),
        ),
      );
}
