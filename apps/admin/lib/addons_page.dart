import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'partners_page.dart';

/// Add-ons: the requests on rides (waiting for the partner, booked, or all), cancelling one with a reason both sides
/// see, and every partner's offers, which the desk can hide from customers (with a note the partner sees) or show
/// again. Service partners themselves are approved on the Partners page, like drivers. The database checks every move.
class AddonsPage extends StatefulWidget {
  const AddonsPage({super.key});
  @override
  State<AddonsPage> createState() => _AddonsPageState();
}

class _AddonsPageState extends State<AddonsPage> {
  bool _openOnly = true;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Add-ons')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            const Expanded(child: Eyebrow('Requests on rides')),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Open', key: Key('addons-open'))),
                ButtonSegment(value: false, label: Text('All', key: Key('addons-all'))),
              ],
              selected: {_openOnly},
              onSelectionChanged: (s) => setState(() => _openOnly = s.first),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const StandInNote('Payment is not connected yet: an add-on\'s price is recorded with the ride, not charged.'),
        const SizedBox(height: 8),
        Loader<List<RideAddon>>(
          key: ValueKey(_openOnly),
          load: (api) => api.adminAddons(openOnly: _openOnly),
          builder: (context, list, reload) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (list.isEmpty)
                Text(_openOnly ? 'No add-ons are waiting or booked.' : 'No add-ons yet.', key: const Key('no-addons')),
              for (final a in list) AddonCard(addon: a, reload: reload),
            ],
          ),
        ),
        const SizedBox(height: 28),
        const Eyebrow('Offers'),
        Loader<List<ServiceOffer>>(
          load: (api) => api.adminOffers(),
          builder: (context, list, reload) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (list.isEmpty) const Text('No partner has made an offer yet.', key: Key('no-offers')),
              for (final o in list) OfferCard(offer: o, reload: reload),
            ],
          ),
        ),
      ],
    ),
  );
}

class AddonCard extends StatelessWidget {
  const AddonCard({super.key, required this.addon, required this.reload});
  final RideAddon addon;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final a = addon;
    final customer = [a.customerName, a.customerEmail].whereType<String>().join(' · ');
    final partner = [a.providerName, a.providerEmail].whereType<String>().join(' · ');
    return Card(
      key: Key('addon-${a.id}'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${a.title} · ${formatCad(a.totalMinor)}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text('${a.when} · ${a.where}'),
                  Text('For ${customer.isEmpty ? 'a customer' : customer} · by ${partner.isEmpty ? 'a partner' : partner}'),
                  if (a.note != null) Text('Note: ${a.note}'),
                  Text(
                    [
                      a.statusText,
                      if (a.status == AddonStatus.requested) 'answer due ${TorontoTime.format(a.respondBy)}',
                      if (a.rideStatus != null) 'ride ${RideStatus.fromDb(a.rideStatus)?.label.toLowerCase() ?? a.rideStatus}',
                    ].join(' · '),
                    key: Key('addon-status-${a.id}'),
                    style: const TextStyle(color: Palette.muted),
                  ),
                ],
              ),
            ),
            if (a.status.isOpen)
              OutlinedButton(
                key: Key('cancel-addon-${a.id}'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
                onPressed: () async {
                  final why = await askWhy(context, 'Cancel ${a.title}', 'Cancel it',
                      label: 'Why (the customer and the partner see this)');
                  if (why == null || !context.mounted) return;
                  await runAction(context, () async {
                    await ApiScope.of(context).cancelAddon(a.id, reason: why);
                    await reload();
                  }, done: 'Cancelled. The customer and the partner see why.');
                },
                child: const Text('Cancel'),
              ),
          ],
        ),
      ),
    );
  }
}

class OfferCard extends StatelessWidget {
  const OfferCard({super.key, required this.offer, required this.reload});
  final ServiceOffer offer;
  final Future<void> Function() reload;

  @override
  Widget build(BuildContext context) {
    final o = offer;
    final api = ApiScope.of(context);
    final who = [o.providerName, o.providerEmail].whereType<String>().join(' · ');
    return Card(
      key: Key('offer-${o.id}'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${o.title} · ${who.isEmpty ? 'a partner' : who}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text('${o.category.label} · ${o.summary}'),
                  Text(
                    [
                      o.standing,
                      if (o.openRequests > 0) '${o.openRequests} open ${o.openRequests == 1 ? 'request' : 'requests'}',
                    ].join(' · '),
                    key: Key('offer-standing-${o.id}'),
                    style: TextStyle(color: o.live ? Palette.ok : Palette.muted),
                  ),
                ],
              ),
            ),
            if (!o.hiddenByDesk)
              OutlinedButton(
                key: Key('hide-offer-${o.id}'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
                onPressed: () async {
                  final why = await askWhy(context, 'Hide ${o.title} from customers', 'Hide',
                      label: 'Why (the partner sees this)');
                  if (why == null || !context.mounted) return;
                  await runAction(context, () async {
                    await api.adminHideOffer(o.id, true, note: why);
                    await reload();
                  }, done: 'Hidden. Requests already made stand.');
                },
                child: const Text('Hide'),
              )
            else
              FilledButton(
                key: Key('show-offer-${o.id}'),
                style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                onPressed: () => runAction(context, () async {
                  await api.adminHideOffer(o.id, false);
                  await reload();
                }, done: 'Shown to customers again.'),
                child: const Text('Show again'),
              ),
          ],
        ),
      ),
    );
  }
}
