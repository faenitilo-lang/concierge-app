import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';

/// The rates per car class. Money is typed in dollars and sent as cents; only what changed is sent. Rides already
/// booked keep the price and cancellation terms they were booked under.
class RatesPage extends StatelessWidget {
  const RatesPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<Rate>>(
        load: (api) => api.rates(),
        builder: (context, rates, reload) => Scaffold(
          appBar: AppBar(title: const Text('Rates')),
          body: ListView(padding: const EdgeInsets.all(20), children: [
            const StandInNote('Sample rates from the prototype. Set your own; changes apply to new quotes only. '
                'Tax is HST 13%.'),
            const SizedBox(height: 16),
            for (final r in rates) _RateCard(rate: r, reload: reload),
          ]),
        ),
      );
}

String _show(String field, int v) => Rate.isMoney(field) ? formatCad(v) : '$v';

class _RateCard extends StatelessWidget {
  const _RateCard({required this.rate, required this.reload});
  final Rate rate;
  final Future<void> Function() reload;
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(rate.category.label, style: Theme.of(context).textTheme.titleLarge)),
              if (!rate.active) const Text('Not offered', style: TextStyle(color: Palette.danger)),
              TextButton(key: Key('edit-${rate.category.db}'), onPressed: () => _edit(context), child: const Text('Edit')),
            ]),
            Wrap(spacing: 24, runSpacing: 6, children: [
              for (final f in Rate.editable)
                Text('${Rate.labels[f]}: ${_show(f, rate.fields[f]!)}', style: const TextStyle(fontSize: 13)),
            ]),
          ]),
        ),
      );

  Future<void> _edit(BuildContext context) async {
    final api = ApiScope.of(context);
    final ctrl = {
      for (final f in Rate.editable)
        f: TextEditingController(text: Rate.isMoney(f) ? formatCad(rate.fields[f]).replaceFirst('CA\$', '') : '${rate.fields[f]}')
    };
    String? problem;
    final changes = await showDialog<Map<String, Object>>(
      context: context,
      builder: (dc) => StatefulBuilder(
        builder: (dc, set) => AlertDialog(
          title: Text('${rate.category.label} rates'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              // Said above the fields so it is seen however far the list is scrolled.
              if (problem != null)
                Padding(padding: const EdgeInsets.only(bottom: 8),
                    child: Text(problem!, key: const Key('rate-problem'), style: const TextStyle(color: Palette.danger))),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final f in Rate.editable)
                    Padding(padding: const EdgeInsets.only(bottom: 8), child: TextField(key: Key('rate-$f'), controller: ctrl[f],
                        decoration: InputDecoration(labelText: Rate.labels[f], prefixText: Rate.isMoney(f) ? 'CA\$ ' : null))),
                ]),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dc), child: const Text('Cancel')),
            FilledButton(
              key: const Key('save-rate'),
              onPressed: () {
                final out = <String, Object>{};
                for (final f in Rate.editable) {
                  final t = ctrl[f]!.text.trim();
                  final v = Rate.isMoney(f) ? parseMinor(t) : int.tryParse(t);
                  if (v == null || v < 0) return set(() => problem = '${Rate.labels[f]}: enter a valid amount.');
                  if (v != rate.fields[f]) out[f] = v;
                }
                Navigator.pop(dc, out);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (changes == null || !context.mounted) return;
    if (changes.isEmpty) return;
    await runAction(context, () async {
      await api.setRate(rate.category, changes);
      await reload();
    }, done: 'Saved. New quotes use these rates.');
  }
}
