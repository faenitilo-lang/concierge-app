import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// Rating a finished ride: 1 to 5 stars and a comment if they like, for 7 days after it ends. The database decides
/// whether it may still be rated; once rated, the rating is shown and cannot be changed.
class RideRatingSection extends StatefulWidget {
  const RideRatingSection({super.key, required this.ride, required this.reload});
  final RideDetail ride;
  final Future<void> Function() reload;
  @override
  State<RideRatingSection> createState() => _RideRatingSectionState();
}

class _RideRatingSectionState extends State<RideRatingSection> {
  int? _stars;
  final _comment = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    final problem = ratingProblem(_stars, _comment.text);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    final text = _comment.text.trim();
    try {
      await ApiScope.of(context).rateRide(widget.ride.summary.id, _stars!, comment: text.isEmpty ? null : text);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await widget.reload();
  }

  Widget _starsRow(int stars, {bool pick = false}) => Row(children: [
        for (var s = 1; s <= 5; s++)
          pick
              ? IconButton(
                  key: Key('rate-star-$s'),
                  tooltip: '$s ${s == 1 ? 'star' : 'stars'}: ${starsLabel(s)}',
                  onPressed: _busy ? null : () => setState(() {
                        _stars = s;
                        _error = null;
                      }),
                  icon: Icon(s <= stars ? Icons.star : Icons.star_border, color: Palette.gold),
                )
              : Icon(s <= stars ? Icons.star : Icons.star_border, color: Palette.gold, size: 22),
        const SizedBox(width: 8),
        if (stars > 0) Flexible(child: Text(starsLabel(stars), key: const Key('rate-label'))),
      ]);

  @override
  Widget build(BuildContext context) {
    final r = widget.ride;
    final given = r.rating;
    if (given != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Eyebrow('Your rating'),
          _starsRow(given.stars),
          if (given.comment != null)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('“${given.comment}”', key: const Key('rated-comment'))),
          const SizedBox(height: 6),
          const Text('Thank you. The desk reads every rating; your chauffeur sees only an overall average.',
              style: TextStyle(color: Palette.muted, fontSize: 13)),
        ]),
      );
    }
    final until = r.rateUntil;
    if (until == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Eyebrow('How was your ride?'),
        _starsRow(_stars ?? 0, pick: true),
        TextField(
          key: const Key('rate-comment'),
          controller: _comment,
          maxLength: ratingCommentMax,
          maxLines: 3,
          minLines: 1,
          enabled: !_busy,
          decoration: const InputDecoration(labelText: 'Anything to tell us? (optional)'),
        ),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(bottom: 8),
              child: Text(_error!, key: const Key('rate-error'), style: const TextStyle(color: Palette.danger))),
        FilledButton(
          key: const Key('rate-send'),
          onPressed: _busy || _stars == null ? null : _send,
          child: Text(_busy ? 'Sending…' : 'Send the rating'),
        ),
        const SizedBox(height: 6),
        Text(
          'You can rate it until ${TorontoTime.format(until)}. The desk reads every rating; your chauffeur sees only '
          'an overall average, never who said what. A rating cannot be changed once sent.',
          key: const Key('rate-until'),
          style: const TextStyle(color: Palette.muted, fontSize: 13),
        ),
      ]),
    );
  }
}
