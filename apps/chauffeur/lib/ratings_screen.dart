import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// How customers rate this chauffeur overall. Only the average and the spread, and only once there are enough
/// ratings that no customer can be recognised: never a ride, a name or a comment.
class RatingsScreen extends StatefulWidget {
  const RatingsScreen({super.key});
  @override
  State<RatingsScreen> createState() => _RatingsScreenState();
}

class _RatingsScreenState extends State<RatingsScreen> {
  RatingSummary? _summary;
  Object? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_summary == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final s = await ApiScope.of(context).myRatingSummary();
      if (mounted) setState(() => _summary = s);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _summary;
    return Scaffold(
      appBar: AppBar(title: const Text('Your ratings')),
      body: s == null
          ? (_error != null
              ? ErrorPanel(_error!, onRetry: _load)
              : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(20), children: [
                if (s.shown)
                  Row(children: [
                    Text(s.average!.toStringAsFixed(1), key: const Key('rating-average'),
                        style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 8),
                    const Icon(Icons.star, color: Palette.gold, size: 32),
                  ]),
                Text(s.sentence, key: const Key('rating-sentence')),
                if (s.stars != null) ...[
                  const SizedBox(height: 16),
                  for (var i = 5; i >= 1; i--)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(children: [
                        SizedBox(width: 56, child: Text('$i ${i == 1 ? 'star' : 'stars'}')),
                        Expanded(
                          child: LinearProgressIndicator(
                            value: s.count == 0 ? 0 : s.stars![i - 1] / s.count,
                            minHeight: 8,
                            color: Palette.gold,
                          ),
                        ),
                        SizedBox(
                          width: 40,
                          child: Text('${s.stars![i - 1]}', key: Key('rating-stars-$i'), textAlign: TextAlign.end),
                        ),
                      ]),
                    ),
                ],
                const SizedBox(height: 16),
                const Text(
                  'Customers can rate a ride for 7 days after it ends. The desk reads every rating and calls about '
                  'low ones; you never see who rated what.',
                  style: TextStyle(color: Palette.muted),
                ),
              ]),
            ),
    );
  }
}
