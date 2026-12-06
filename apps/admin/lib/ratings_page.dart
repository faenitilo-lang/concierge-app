import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'partners_page.dart';

/// Customers' ratings of finished rides: the low ones nobody has followed up first, then every one; and each
/// chauffeur's standing, lowest average first. The desk says what it did about a low rating; that is kept.
class RatingsPage extends StatefulWidget {
  const RatingsPage({super.key});
  @override
  State<RatingsPage> createState() => _RatingsPageState();
}

class _RatingsPageState extends State<RatingsPage> {
  bool _waitingOnly = true;

  Future<void> _followUp(BuildContext context, DeskRating r, Future<void> Function() reload) async {
    final note = await askWhy(context, 'Follow up: ${r.stars} ${r.stars == 1 ? 'star' : 'stars'}', 'Save',
        label: 'What was done (kept for the desk; the customer and chauffeur do not see it)');
    if (note == null || !context.mounted) return;
    await runAction(context, () async {
      final already = await ApiScope.of(context).followUpRating(r.rideId, note.trim());
      await reload();
      if (already) throw const ApiException('Someone already followed this up.');
    }, done: 'Saved.');
  }

  Widget _card(BuildContext context, DeskRating r, Future<void> Function() reload) => Card(
        key: Key('rating-${r.rideId}'),
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              for (var s = 1; s <= 5; s++)
                Icon(s <= r.stars ? Icons.star : Icons.star_border, size: 18,
                    color: r.low ? Palette.danger : Palette.gold),
              const SizedBox(width: 8),
              Expanded(child: Text(starsLabel(r.stars), style: const TextStyle(fontWeight: FontWeight.w600))),
              Text('Rated ${TorontoTime.format(r.ratedAt)}', style: const TextStyle(color: Palette.muted, fontSize: 12)),
            ]),
            const SizedBox(height: 4),
            Text(
              [
                r.title,
                if (r.category != null) r.category!.label,
                TorontoTime.format(r.pickupAt),
              ].join(' · '),
            ),
            Text(
              'Customer: ${r.customerName ?? 'account closed'} · Chauffeur: ${r.chauffeurName ?? 'no longer a chauffeur'}',
              key: Key('rating-people-${r.rideId}'),
              style: const TextStyle(color: Palette.muted),
            ),
            if (r.comment != null)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text('“${r.comment}”', key: Key('rating-comment-${r.rideId}'))),
            const SizedBox(height: 8),
            if (r.followedUpAt != null)
              Text('Followed up ${TorontoTime.format(r.followedUpAt!)}: ${r.followUpNote ?? ''}',
                  key: Key('rating-followed-${r.rideId}'), style: const TextStyle(color: Palette.ok))
            else if (r.low)
              OutlinedButton(
                key: Key('follow-up-${r.rideId}'),
                onPressed: () => _followUp(context, r, reload),
                child: const Text('Follow up'),
              ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Ratings'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('To follow up', key: Key('ratings-waiting'))),
                  ButtonSegment(value: false, label: Text('All', key: Key('ratings-all'))),
                ],
                selected: {_waitingOnly},
                onSelectionChanged: (s) => setState(() => _waitingOnly = s.first),
              ),
            ),
          ],
        ),
        body: Loader<DeskRatings>(
          key: ValueKey(_waitingOnly),
          load: (api) => api.adminRatings(waitingOnly: _waitingOnly),
          builder: (context, d, reload) => RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.all(20), children: [
              if (d.ratings.isEmpty)
                Text(_waitingOnly ? 'No low ratings waiting.' : 'No ratings yet.', key: const Key('no-ratings')),
              for (final r in d.ratings) _card(context, r, reload),
              const SizedBox(height: 12),
              const Eyebrow('Chauffeurs, lowest average first'),
              if (d.chauffeurs.isEmpty) const Text('Nobody rated yet.'),
              for (final c in d.chauffeurs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '${c.name}: ${c.average.toStringAsFixed(1)} from ${c.count} '
                    '${c.count == 1 ? 'rating' : 'ratings'} · ${c.low} of 3 stars or fewer',
                    key: Key('standing-${c.name}'),
                  ),
                ),
              const SizedBox(height: 8),
              const Text(
                'Customers rate a ride for 7 days after it ends. A chauffeur sees only their own average, once they '
                'have 5 ratings; never a ride, a name or a comment. A closed account\'s comments are removed.',
                style: TextStyle(color: Palette.muted, fontSize: 12),
              ),
            ]),
          ),
        ),
      );
}
