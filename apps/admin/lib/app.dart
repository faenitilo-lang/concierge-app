import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'chauffeurs_page.dart';
import 'rates_page.dart';
import 'rides_page.dart';

class AdminApp extends StatelessWidget {
  const AdminApp({super.key, required this.api});
  final ConciergeApi api;
  @override
  Widget build(BuildContext context) => ApiScope(
        api: api,
        child: MaterialApp(
          title: 'CONCIERGE Desk',
          debugShowCheckedModeBanner: false,
          theme: conciergeTheme(brightness: Brightness.light),
          home: AuthGate(
            api: api,
            signIn: (_) => SignInScreen(api: api, subtitle: 'The CONCIERGE desk.', allowSignUp: false),
            signedIn: (_) => const AdminGate(),
          ),
        ),
      );
}

/// Only an admin gets past here (the database checks again on every call).
class AdminGate extends StatefulWidget {
  const AdminGate({super.key});
  @override
  State<AdminGate> createState() => _AdminGateState();
}

class _AdminGateState extends State<AdminGate> {
  Future<String?>? _role;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _role ??= ApiScope.of(context).myRole();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
        future: _role,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Scaffold(body: Center(child: CircularProgressIndicator()));
          }
          if (snap.hasError) {
            return Scaffold(body: ErrorPanel(snap.error!, onRetry: () => setState(() => _role = ApiScope.of(context).myRole())));
          }
          if (snap.data != 'admin') {
            return Scaffold(
              body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('This is for the CONCIERGE desk.', key: Key('not-admin')),
                const SizedBox(height: 12),
                TextButton(onPressed: ApiScope.of(context).signOut, child: const Text('Sign out')),
              ])),
            );
          }
          return const AdminShell();
        },
      );
}

class AdminShell extends StatefulWidget {
  const AdminShell({super.key});
  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int _tab = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Row(children: [
          NavigationRail(
            selectedIndex: _tab,
            labelType: NavigationRailLabelType.all,
            leading: const Padding(padding: EdgeInsets.symmetric(vertical: 20), child: Text('DESK',
                style: TextStyle(fontFamily: 'serif', letterSpacing: 4))),
            trailing: Padding(padding: const EdgeInsets.only(top: 20), child: IconButton(tooltip: 'Sign out',
                onPressed: ApiScope.of(context).signOut, icon: const Icon(Icons.logout))),
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: const [
              NavigationRailDestination(icon: Icon(Icons.route_outlined), label: Text('Rides')),
              NavigationRailDestination(icon: Icon(Icons.badge_outlined), label: Text('Chauffeurs')),
              NavigationRailDestination(icon: Icon(Icons.payments_outlined), label: Text('Rates')),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: switch (_tab) { 0 => const RidesPage(), 1 => const ChauffeursPage(), _ => const RatesPage() }),
        ]),
      );
}

/// Loads a list, with an error and Try again, and pull to reload.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder});
  final Future<T> Function(ConciergeApi api) load;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;
  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  T? _data;
  Object? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _reload();
    }
  }

  Future<void> _reload() async {
    try {
      final d = await widget.load(ApiScope.of(context));
      if (!mounted) return;
      setState(() {
        _data = d;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    if (d == null) return _error != null ? ErrorPanel(_error!, onRetry: _reload) : const Center(child: CircularProgressIndicator());
    return widget.builder(context, d, _reload);
  }
}

Future<void> runAction(BuildContext context, Future<void> Function() action, {String? done}) async {
  final m = ScaffoldMessenger.of(context);
  try {
    await action();
    if (done != null) m.showSnackBar(SnackBar(content: Text(done)));
  } on ApiException catch (e) {
    m.showSnackBar(SnackBar(content: Text(e.message, key: const Key('action-error'))));
  }
}
