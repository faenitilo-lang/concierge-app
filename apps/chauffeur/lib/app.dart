import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'apply_screen.dart';
import 'cars_tab.dart';
import 'documents_tab.dart';
import 'drive_tab.dart';
import 'hours_tab.dart';
import 'journeys_tab.dart';
import 'lost_screen.dart';
import 'notices_open.dart';
import 'pickers.dart';
import 'ratings_screen.dart';
import 'services_tab.dart';
import 'stays_tab.dart';

/// CONCIERGE Partner: for chauffeurs, owner-drivers, car owners, fleets and service partners.
/// Customers see the name the desk approved with the partner application, not this one.
const partnerNameNote = 'Customers see the name on your partner application; ask the desk to change it.';

class ChauffeurApp extends StatelessWidget {
  const ChauffeurApp({super.key, required this.api, this.refreshEvery = const Duration(seconds: 10), this.now,
      this.pickers = const Pickers()});
  final ConciergeApi api;

  /// How often offers and rides are read again (null in tests).
  final Duration? refreshEvery;
  final DateTime Function()? now;
  final Pickers pickers;

  @override
  Widget build(BuildContext context) => ApiScope(
        api: api,
        child: MaterialApp(
          title: 'CONCIERGE Partner',
          debugShowCheckedModeBanner: false,
          theme: conciergeTheme(),
          home: AuthGate(
            api: api,
            signIn: (_) => SignInScreen(api: api, subtitle: 'For chauffeurs, car owners, service partners and hosts.'),
            signedIn: (_) => PartnerHome(refreshEvery: refreshEvery, now: now, pickers: pickers),
          ),
        ),
      );
}

enum PartnerTab {
  drive('Drive', Icons.directions_car_filled_outlined),
  journeys('Journeys', Icons.auto_awesome_outlined),
  requests('Requests', Icons.inbox_outlined),
  stays('Stays', Icons.event_available_outlined),
  documents('Documents', Icons.badge_outlined),
  cars('Cars', Icons.garage_outlined),
  offers('Offers', Icons.storefront_outlined),
  places('Places', Icons.villa_outlined),
  hours('Hours', Icons.schedule);

  const PartnerTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// The tabs this person has: Drive, Journeys and Hours once they are a chauffeur, Cars once approved to provide cars,
/// Requests and Offers once approved for services, Stays and Places once approved as a host, Documents always (an applicant uploads them before the desk can
/// approve).
List<PartnerTab> tabsFor(PartnerStatus s) => [
      if (s.isChauffeur) PartnerTab.drive,
      if (s.isChauffeur) PartnerTab.journeys,
      if (s.offersServices) PartnerTab.requests,
      if (s.hosts) PartnerTab.stays,
      PartnerTab.documents,
      if (s.ownsCars) PartnerTab.cars,
      if (s.offersServices) PartnerTab.offers,
      if (s.hosts) PartnerTab.places,
      if (s.isChauffeur) PartnerTab.hours,
    ];

/// Someone with nothing yet (no application, not a chauffeur, nothing approved) is asked to apply first.
bool needsToApply(PartnerStatus s) => s.application == null && !s.isChauffeur && s.approvedKinds.isEmpty;

class PartnerHome extends StatefulWidget {
  const PartnerHome({super.key, this.refreshEvery, this.now, this.pickers = const Pickers()});
  final Duration? refreshEvery;
  final DateTime Function()? now;
  final Pickers pickers;
  @override
  State<PartnerHome> createState() => _PartnerHomeState();
}

class _PartnerHomeState extends State<PartnerHome> {
  PartnerStatus? _status;
  Object? _error;
  PartnerTab _tab = PartnerTab.drive;

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_status == null && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final s = await _api.partnerStatus();
      if (!mounted) return;
      setState(() {
        _status = s;
        _error = null;
        final tabs = tabsFor(s);
        if (!tabs.contains(_tab)) _tab = tabs.first;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _openApply({PartnerApplication? from}) async {
    final sent = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => ApplyScreen(previous: from, approved: _status?.approvedKinds ?? const {})));
    if (sent == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    final signOut = PopupMenuButton<String>(
      key: const Key('account-menu'),
      tooltip: 'Account',
      icon: const Icon(Icons.account_circle_outlined),
      onSelected: (v) {
        if (v == 'sign-out') {
          _api.signOut();
          return;
        }
        Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => switch (v) {
                  'help' => const HelpScreen(askHere: 'Contact the CONCIERGE desk.'),
                  'details' => const DetailsScreen(note: partnerNameNote),
                  'ratings' => const RatingsScreen(),
                  'lost' => const LostItemsScreen(),
                  _ => const CloseAccountScreen(),
                }));
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'details', child: Text('Your details', key: Key('menu-details'))),
        if (s?.isChauffeur ?? false)
          const PopupMenuItem(value: 'ratings', child: Text('Your ratings', key: Key('menu-ratings'))),
        if (s?.isChauffeur ?? false)
          const PopupMenuItem(value: 'lost', child: Text('Lost property', key: Key('menu-lost'))),
        const PopupMenuItem(value: 'help', child: Text('Privacy, terms and help', key: Key('menu-help'))),
        const PopupMenuItem(value: 'sign-out', child: Text('Sign out', key: Key('menu-sign-out'))),
        const PopupMenuItem(value: 'close', child: Text('Close my account', key: Key('menu-close'))),
      ],
    );
    if (s == null) {
      return Scaffold(
        appBar: AppBar(title: const Wordmark(size: 18), actions: [signOut]),
        body: _error != null ? ErrorPanel(_error!, onRetry: _load) : const Center(child: CircularProgressIndicator()),
      );
    }
    if (needsToApply(s)) return ApplyScreen(approved: const {}, onSent: _load, actions: [signOut]);

    final tabs = tabsFor(s);
    final index = tabs.indexOf(_tab);
    final app = s.application;
    final canApplyMore = app == null || app.status == ApplicationStatus.approved;
    return Scaffold(
      appBar: AppBar(
        title: Text(_tab.label),
        actions: [
          if (canApplyMore && PartnerKind.values.any((k) => !s.approvedKinds.contains(k)))
            IconButton(key: const Key('apply-more'), tooltip: 'Apply to do more', onPressed: _openApply,
                icon: const Icon(Icons.add_business_outlined)),
          NoticesBell(open: openPartnerNotice, refreshEvery: widget.refreshEvery),
          signOut,
        ],
      ),
      body: Column(children: [
        if (app != null && app.status != ApplicationStatus.approved)
          _ApplicationBanner(app: app, onEdit: () => _openApply(from: app)),
        Expanded(
          child: IndexedStack(index: index, children: [
            for (final t in tabs)
              switch (t) {
                PartnerTab.drive => DriveTab(
                    invitations: s.invitations, onPartnerChanged: _load, refreshEvery: widget.refreshEvery, now: widget.now),
                PartnerTab.journeys => const JourneysTab(),
                PartnerTab.documents => DocumentsTab(status: s, onChanged: _load, pickers: widget.pickers, now: widget.now),
                PartnerTab.cars => CarsTab(status: s, onChanged: _load),
                PartnerTab.requests => const RequestsTab(),
                PartnerTab.offers => const OffersTab(),
                PartnerTab.stays => const StaysTab(),
                PartnerTab.places => PlacesTab(pickers: widget.pickers),
                PartnerTab.hours => HoursTab(saved: s.availability, onChanged: _load),
              },
          ]),
        ),
      ]),
      bottomNavigationBar: tabs.length < 2
          ? null
          : NavigationBar(
              selectedIndex: index,
              onDestinationSelected: (i) => setState(() => _tab = tabs[i]),
              destinations: [
                for (final t in tabs)
                  NavigationDestination(key: Key('tab-${t.name}'), icon: Icon(t.icon), label: t.label),
              ],
            ),
    );
  }
}

class _ApplicationBanner extends StatelessWidget {
  const _ApplicationBanner({required this.app, required this.onEdit});
  final PartnerApplication app;
  final VoidCallback onEdit;
  @override
  Widget build(BuildContext context) {
    final (text, button) = switch (app.status) {
      ApplicationStatus.submitted => (
          'Your application as ${app.kind.label.toLowerCase()} is with the desk. Upload your documents; '
              'the desk approves you once they are checked.',
          'Change it'
        ),
      ApplicationStatus.changesRequested => ('The desk asked for changes: ${app.reviewNote ?? ''}', 'Change it'),
      ApplicationStatus.rejected => ('Your application was not approved: ${app.reviewNote ?? ''}', 'Apply again'),
      ApplicationStatus.approved => ('', ''),
    };
    return Material(
      key: const Key('application-banner'),
      color: app.status == ApplicationStatus.submitted ? Palette.ink2 : Palette.danger.withValues(alpha: .18),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
        child: Row(children: [
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
          TextButton(key: const Key('edit-application'), onPressed: onEdit, child: Text(button)),
        ]),
      ),
    );
  }
}
