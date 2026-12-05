import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'ride_screen.dart';

/// Every ride of this customer: what is coming up, then what is past.
class TripsScreen extends StatefulWidget {
  const TripsScreen({super.key});
  @override
  State<TripsScreen> createState() => TripsScreenState();
}

class TripsScreenState extends State<TripsScreen> {
  List<RideSummary>? _rides;
  Object? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      reload();
    }
  }

  Future<void> reload() async {
    try {
      final rides = await ApiScope.of(context).myRides();
      if (!mounted) return;
      setState(() {
        _rides = rides;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rides = _rides;
    final upcoming = [for (final r in rides ?? const <RideSummary>[]) if (r.status.isOpen) r]
      ..sort((a, b) => a.pickupAt.compareTo(b.pickupAt));
    final past = [for (final r in rides ?? const <RideSummary>[]) if (r.status.isFinal) r];
    return Scaffold(
      appBar: AppBar(title: const Text('Trips')),
      body: rides == null
          ? (_error != null ? ErrorPanel(_error!, onRetry: reload) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: reload,
              child: rides.isEmpty
                  ? ListView(children: const [
                      SizedBox(height: 120),
                      Center(child: Text('No trips yet. Your rides will appear here.')),
                    ])
                  : ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
                      if (upcoming.isNotEmpty) ...[const Eyebrow('Upcoming'), for (final r in upcoming) _RideTile(r)],
                      if (past.isNotEmpty) ...[const SizedBox(height: 16), const Eyebrow('Past'), for (final r in past) _RideTile(r)],
                    ]),
            ),
    );
  }
}

class _RideTile extends StatelessWidget {
  const _RideTile(this.ride);
  final RideSummary ride;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Card(
          child: ListTile(
            key: Key('trip-${ride.id}'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            title: Text(ride.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(children: [StatusPill(ride.status), const SizedBox(width: 8),
                Expanded(child: Text(TorontoTime.format(ride.pickupAt), style: const TextStyle(fontSize: 12)))]),
            ),
            trailing: Text(formatCad(ride.amountDue)),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RideScreen(rideId: ride.id))),
          ),
        ),
      );
}
