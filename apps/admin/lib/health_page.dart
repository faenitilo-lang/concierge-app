import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';

/// Which desk page handles each check (the rail's order). A check not listed here has no page to open.
const healthPage = <String, (int, String)>{
  'rides_unserved': (0, 'Rides'),
  'documents_waiting': (3, 'Partners'),
  'documents_expiring': (3, 'Partners'),
  'journeys_waiting': (4, 'Journeys'),
  'journeys_crew': (4, 'Journeys'),
  'invoices_overdue': (5, 'Business'),
  'travel_waiting': (8, 'Travel'),
  'chats_waiting': (9, 'Chat'),
  'ratings_waiting': (13, 'Ratings'),
  'lost_unanswered': (14, 'Lost property'),
  'lost_found': (14, 'Lost property'),
};

/// The sentence at the top of the page. A job is only called running when the database said so.
String healthSummary(List<HealthCheck> checks) {
  if (checks.any((c) => c.isProblem)) {
    return 'A scheduled job seems stopped: work it should have done is still waiting. In Supabase, open '
        'Database > Cron and look at the job\'s last runs.';
  }
  if (!checks.any((c) => c.kind == HealthKind.job)) return 'The scheduled jobs could not be checked.';
  return 'The scheduled jobs are running.';
}

/// Health: whether the scheduled jobs are running, and what is waiting for the desk (the database's `admin_health`).
class HealthPage extends StatefulWidget {
  const HealthPage({super.key, this.onOpen});

  /// Opens a desk page by its place on the rail.
  final void Function(int tab)? onOpen;
  @override
  State<HealthPage> createState() => _HealthPageState();
}

class _HealthPageState extends State<HealthPage> {
  int _round = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Health'), actions: [
          IconButton(
            key: const Key('refresh-health'),
            tooltip: 'Check again',
            onPressed: () => setState(() => _round++),
            icon: const Icon(Icons.refresh),
          ),
        ]),
        body: Loader<List<HealthCheck>>(
          key: ValueKey('health-$_round'),
          load: (api) => api.adminHealth(),
          builder: (context, checks, _) {
            final problem = checks.any((c) => c.isProblem);
            return ListView(padding: const EdgeInsets.all(20), children: [
              Text(healthSummary(checks), key: const Key('health-summary'),
                  style: TextStyle(fontWeight: FontWeight.w600, color: problem ? Palette.danger : null)),
              for (final kind in HealthKind.values)
                if (checks.any((c) => c.kind == kind)) ...[
                  const SizedBox(height: 20),
                  Eyebrow(kind.heading),
                  for (final c in checks.where((c) => c.kind == kind)) _row(c),
                ],
            ]);
          },
        ),
      );

  Widget _row(HealthCheck c) {
    final page = healthPage[c.key];
    final colour = c.isProblem ? Palette.danger : (c.count > 0 ? Palette.gold : Palette.muted);
    return ListTile(
      key: Key('health-${c.key}'),
      contentPadding: EdgeInsets.zero,
      title: Text(c.label),
      leading: Text('${c.count}', key: Key('health-count-${c.key}'),
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: colour)),
      trailing: page != null && c.count > 0 && widget.onOpen != null
          ? OutlinedButton(
              key: Key('open-${c.key}'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
              onPressed: () => widget.onOpen!(page.$1),
              child: Text('Open ${page.$2}'),
            )
          : null,
    );
  }
}
