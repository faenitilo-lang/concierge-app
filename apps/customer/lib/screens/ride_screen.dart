import 'dart:async';

import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import '../app.dart';
import 'addons_screens.dart';
import 'lost_property.dart';
import 'ride_event_section.dart';
import 'ride_note_section.dart';
import 'ride_rating_section.dart';

/// One ride: where it stands, the chauffeur and car, the price, its add-ons, the history, and cancelling (fee shown
/// first).
class RideScreen extends StatefulWidget {
  const RideScreen({super.key, required this.rideId});
  final String rideId;
  @override
  State<RideScreen> createState() => _RideScreenState();
}

class _RideScreenState extends State<RideScreen> {
  RideDetail? _ride;
  Object? _loadError;
  String? _actionError;
  bool _cancelling = false;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ride == null && _loadError == null) _load();
    final every = RefreshScope.of(context);
    _timer?.cancel();
    if (every != null) {
      _timer = Timer.periodic(every, (_) => _load(quiet: true));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    try {
      final d = await ApiScope.of(context).rideDetail(widget.rideId);
      if (!mounted) return;
      setState(() {
        _ride = d;
        _loadError = null;
      });
      if (d.summary.status.isFinal) _timer?.cancel();
    } on ApiException catch (e) {
      if (mounted && !quiet) setState(() => _loadError = e);
    }
  }

  Future<void> _cancel() async {
    if (_cancelling) return;
    final api = ApiScope.of(context);
    setState(() {
      _cancelling = true;
      _actionError = null;
    });
    try {
      final terms = await api.cancelTerms(widget.rideId);
      if (!mounted) return;
      if (!terms.canCancel) {
        setState(() => _actionError = terms.message);
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Cancel this ride?'),
          content: Text(terms.message, key: const Key('cancel-message')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep the ride')),
            FilledButton(key: const Key('confirm-cancel'), onPressed: () => Navigator.pop(c, true),
                child: Text(terms.fee == 0 ? 'Cancel ride' : 'Cancel and pay ${formatCad(terms.fee)}')),
          ],
        ),
      );
      if (ok != true) return;
      await api.cancel(widget.rideId, terms.fee);
      await _load();
    } on ApiException catch (e) {
      if (mounted) setState(() => _actionError = e.message);
    } finally {
      if (mounted) setState(() => _cancelling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _ride;
    return Scaffold(
      appBar: AppBar(title: const Text('Your ride')),
      body: r == null
          ? (_loadError != null ? ErrorPanel(_loadError!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
                Align(alignment: Alignment.centerLeft, child: StatusPill(r.summary.status)),
                const SizedBox(height: 12),
                Text(r.summary.title, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 6),
                Text('${r.summary.category.label} · ${TorontoTime.format(r.summary.pickupAt)}',
                    style: const TextStyle(color: Palette.muted)),
                const SizedBox(height: 20),
                _StatusCard(ride: r),
                RideNoteSection(ride: r, reload: _load),
                RideRatingSection(ride: r, reload: _load),
                RideLostSection(ride: r),
                const SizedBox(height: 20),
                const Eyebrow('Price'),
                PriceLines(lines: r.lines, total: r.summary.total),
                if (r.creditUsed > 0) ...[
                  const SizedBox(height: 6),
                  Text(
                    r.summary.status == RideStatus.cancelled || r.summary.status == RideStatus.noDriver
                        ? 'Wallet credit used: ${formatCad(r.creditUsed)}. It went back to your wallet, less any '
                            'cancellation fee.'
                        : 'Wallet credit used: ${formatCad(r.creditUsed)}. To pay: '
                            '${formatCad(r.summary.total - r.creditUsed)}.',
                    key: const Key('ride-credit'),
                  ),
                ],
                if (r.summary.status == RideStatus.cancelled) ...[
                  const SizedBox(height: 10),
                  Text((r.summary.cancellationCharged ?? 0) == 0
                      ? 'Cancelled at no charge.'
                      : 'Cancellation fee: ${formatCad(r.summary.cancellationCharged)}.', key: const Key('cancel-result')),
                ],
                const SizedBox(height: 8),
                const StandInNote('Payment is not connected yet: nothing has been charged.'),
                RideAddonsSection(rideId: widget.rideId),
                RideEventSection(rideId: widget.rideId, pickupAt: r.summary.pickupAt,
                    canChange: !r.summary.status.isFinal),
                const SizedBox(height: 24),
                const Eyebrow('History'),
                for (final e in r.events.reversed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 92, child: Text(TorontoTime.format(e.at).split(' · ').last,
                          style: const TextStyle(fontSize: 12, color: Palette.muted))),
                      Expanded(child: Text(e.note)),
                    ]),
                  ),
                if (_actionError != null)
                  Padding(padding: const EdgeInsets.only(top: 12), child: Text(_actionError!, key: const Key('ride-error'),
                      style: const TextStyle(color: Palette.danger))),
                if (r.summary.status.customerCanCancel) ...[
                  const SizedBox(height: 16),
                  OutlinedButton(key: const Key('cancel'), onPressed: _cancelling ? null : _cancel,
                      child: Text(_cancelling ? 'One moment…' : 'Cancel ride')),
                ],
              ]),
            ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.ride});
  final RideDetail ride;
  @override
  Widget build(BuildContext context) {
    final s = ride.summary.status;
    final String headline;
    String? line;
    switch (s) {
      case RideStatus.searching || RideStatus.offered:
        headline = 'Finding your chauffeur';
        line = ride.summary.pickupAt.difference(DateTime.now()).inHours >= 2
            ? 'We confirm a chauffeur ahead of your pickup.'
            : 'This usually takes a minute or two.';
      case RideStatus.noDriver:
        headline = 'No chauffeur was free';
        line = 'Nothing was charged. Try again, or reserve for later.';
      case RideStatus.cancelled:
        headline = 'Cancelled';
      case RideStatus.completed:
        headline = 'Thank you for riding with CONCIERGE';
      default:
        headline = switch (s) {
          RideStatus.accepted => '${ride.chauffeurName ?? 'Your chauffeur'} is confirmed',
          RideStatus.enRoute => '${ride.chauffeurName ?? 'Your chauffeur'} is on the way',
          RideStatus.arrived => '${ride.chauffeurName ?? 'Your chauffeur'} has arrived',
          _ => 'On your journey',
        };
        line = ride.vehicle?.line;
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(headline, key: const Key('status-headline'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          if (line != null) ...[const SizedBox(height: 6), Text(line, style: const TextStyle(color: Palette.muted))],
        ]),
      ),
    );
  }
}
