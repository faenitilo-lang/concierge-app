import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'accounts_page.dart';
import 'addons_page.dart';
import 'business_page.dart';
import 'chat_page.dart';
import 'chauffeurs_page.dart';
import 'events_page.dart';
import 'health_page.dart';
import 'journeys_page.dart';
import 'lost_page.dart';
import 'partners_page.dart';
import 'rates_page.dart';
import 'ratings_page.dart';
import 'rides_page.dart';
import 'travel_page.dart';
import 'wallet_page.dart';

class AdminApp extends StatelessWidget {
  const AdminApp({super.key, required this.api, this.openUrl = openInBrowser, this.now, this.pickDate = pickInvoiceEnd});
  final ConciergeApi api;

  /// The clock and the invoice date picker (tests pass their own).
  final DateTime Function()? now;
  final InvoiceDatePicker pickDate;

  /// Opens a document's short-lived link (tests pass their own).
  final UrlOpener openUrl;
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
            signedIn: (_) => AdminGate(openUrl: openUrl, now: now, pickDate: pickDate),
          ),
        ),
      );
}

/// Only an admin gets past here (the database checks again on every call).
class AdminGate extends StatefulWidget {
  const AdminGate({super.key, required this.openUrl, this.now, this.pickDate = pickInvoiceEnd});
  final UrlOpener openUrl;
  final DateTime Function()? now;
  final InvoiceDatePicker pickDate;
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
          return AdminShell(openUrl: widget.openUrl, now: widget.now, pickDate: widget.pickDate);
        },
      );
}

class AdminShell extends StatefulWidget {
  const AdminShell({super.key, required this.openUrl, this.now, this.pickDate = pickInvoiceEnd});
  final UrlOpener openUrl;
  final DateTime Function()? now;
  final InvoiceDatePicker pickDate;
  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int _tab = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Row(children: [
          // Fifteen pages do not fit a short window: the rail scrolls then.
          LayoutBuilder(builder: (context, box) => SingleChildScrollView(
            key: const Key('desk-rail'),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: IntrinsicHeight(child: NavigationRail(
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
              NavigationRailDestination(icon: Icon(Icons.fact_check_outlined), label: Text('Partners')),
              NavigationRailDestination(icon: Icon(Icons.auto_awesome_outlined), label: Text('Journeys')),
              NavigationRailDestination(icon: Icon(Icons.business_outlined), label: Text('Business')),
              NavigationRailDestination(icon: Icon(Icons.account_balance_wallet_outlined), label: Text('Wallets')),
              NavigationRailDestination(icon: Icon(Icons.spa_outlined), label: Text('Add-ons')),
              NavigationRailDestination(icon: Icon(Icons.luggage_outlined), label: Text('Travel')),
              NavigationRailDestination(icon: Icon(Icons.forum_outlined), label: Text('Chat')),
              NavigationRailDestination(icon: Icon(Icons.celebration_outlined), label: Text('Events')),
              NavigationRailDestination(icon: Icon(Icons.monitor_heart_outlined), label: Text('Health')),
              NavigationRailDestination(icon: Icon(Icons.person_off_outlined), label: Text('Accounts')),
              NavigationRailDestination(icon: Icon(Icons.star_outline), label: Text('Ratings')),
              NavigationRailDestination(icon: Icon(Icons.search), label: Text('Lost property')),
            ],
          ))),
          )),
          const VerticalDivider(width: 1),
          Expanded(child: switch (_tab) {
            0 => const RidesPage(),
            1 => const ChauffeursPage(),
            2 => const RatesPage(),
            3 => PartnersPage(openUrl: widget.openUrl),
            4 => JourneysPage(now: widget.now),
            5 => BusinessPage(now: widget.now, pickDate: widget.pickDate),
            6 => const WalletPage(),
            7 => const AddonsPage(),
            8 => const TravelPage(),
            9 => const DeskChatsPage(),
            10 => const EventsPage(),
            11 => HealthPage(onOpen: (i) => setState(() => _tab = i)),
            12 => const AccountsPage(),
            13 => const RatingsPage(),
            _ => const LostPage(),
          }),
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
    // The newest result replaces any still showing; a queue would show an old one first.
    if (done != null) {
      m
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(done)));
    }
  } on ApiException catch (e) {
    m.hideCurrentSnackBar();
    m.showSnackBar(SnackBar(content: Text(e.message, key: const Key('action-error'))));
  }
}

/// Opens a link in a new browser tab.
Future<void> openInBrowser(Uri url) async {
  if (!await launchUrl(url, webOnlyWindowName: '_blank')) throw const ApiException('Could not open the file. Try again.');
}
