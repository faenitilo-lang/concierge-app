import 'dart:async';

import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'drive_screen.dart';

class ChauffeurApp extends StatelessWidget {
  const ChauffeurApp({super.key, required this.api, this.refreshEvery = const Duration(seconds: 10), this.now});
  final ConciergeApi api;

  /// How often offers and rides are read again (null in tests).
  final Duration? refreshEvery;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) => ApiScope(
        api: api,
        child: MaterialApp(
          title: 'CONCIERGE Chauffeur',
          debugShowCheckedModeBanner: false,
          theme: conciergeTheme(),
          home: AuthGate(
            api: api,
            signIn: (_) => SignInScreen(api: api, subtitle: 'For CONCIERGE chauffeurs.'),
            signedIn: (_) => ChauffeurHome(refreshEvery: refreshEvery, now: now),
          ),
        ),
      );
}

/// Online or not, offers waiting for an answer, and the rides this chauffeur is driving.
class ChauffeurHome extends StatefulWidget {
  const ChauffeurHome({super.key, this.refreshEvery, this.now});
  final Duration? refreshEvery;
  final DateTime Function()? now;
  @override
  State<ChauffeurHome> createState() => _ChauffeurHomeState();
}

class _ChauffeurHomeState extends State<ChauffeurHome> {
  ChauffeurMe? _me;
  bool _loaded = false;
  List<OfferView> _offers = const [];
  List<RideSummary> _rides = const [];
  Object? _error;
  String? _notice;
  final _answering = <String>{};
  bool _switching = false;
  Place? _where;
  Timer? _timer;

  ConciergeApi get _api => ApiScope.of(context);
  DateTime _now() => (widget.now ?? DateTime.now)();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded && _error == null) _load();
    _timer?.cancel();
    final every = widget.refreshEvery;
    if (every != null) _timer = Timer.periodic(every, (_) => _load(quiet: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    try {
      final me = await _api.chauffeurMe();
      final offers = me == null ? const <OfferView>[] : await _api.myOffers();
      final rides = me == null ? const <RideSummary>[] : await _api.myDrives();
      if (!mounted) return;
      setState(() {
        _me = me;
        _offers = offers;
        _rides = [for (final r in rides) if (r.status.isOpen) r];
        _loaded = true;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted && !quiet) setState(() => _error = e);
    }
  }

  Future<void> _setOnline(bool online) async {
    if (_switching) return;
    setState(() {
      _switching = true;
      _notice = null;
    });
    try {
      await _api.setOnline(online, lat: _where?.lat, lng: _where?.lng);
      await _load();
    } on ApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _answer(OfferView o, bool accept) async {
    if (_answering.contains(o.offer.id)) return;
    setState(() {
      _answering.add(o.offer.id);
      _notice = null;
    });
    try {
      final r = await _api.respondOffer(o.offer.id, accept);
      if (mounted && r.message != null) setState(() => _notice = r.message);
      await _load();
    } on ApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
      await _load(quiet: true);
    } finally {
      if (mounted) setState(() => _answering.remove(o.offer.id));
    }
  }

  Future<void> _pickWhere() async {
    final p = await showModalBottomSheet<Place>(
      context: context,
      builder: (c) => ListView(children: [
        const Padding(padding: EdgeInsets.all(16),
            child: StandInNote('Your location comes from the phone once maps are connected. For now, choose where you are.')),
        for (final p in samplePlaces) ListTile(title: Text(p.label), onTap: () => Navigator.pop(c, p)),
      ]),
    );
    if (p != null) setState(() => _where = p);
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return Scaffold(body: _error != null ? ErrorPanel(_error!, onRetry: _load) : const Center(child: CircularProgressIndicator()));
    }
    final me = _me;
    if (me == null) {
      return Scaffold(
        appBar: AppBar(title: const Wordmark(size: 18), actions: [IconButton(onPressed: _api.signOut, icon: const Icon(Icons.logout))]),
        body: const Padding(
          padding: EdgeInsets.all(24),
          child: Text('This account is not a chauffeur yet. Ask the CONCIERGE desk to add you, then sign in again.',
              key: Key('not-chauffeur')),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text('Hello, ${me.displayName}'), actions: [
        IconButton(tooltip: 'Sign out', onPressed: _api.signOut, icon: const Icon(Icons.logout)),
      ]),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
          Card(
            child: Column(children: [
              SwitchListTile(
                key: const Key('online'),
                title: Text(me.online ? 'You are online' : 'You are offline',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(me.approved
                    ? (me.online ? 'Offers come to you.' : 'Go online to receive offers.')
                    : 'Your account is waiting for approval.'),
                value: me.online,
                onChanged: _switching ? null : _setOnline,
              ),
              ListTile(
                key: const Key('where'),
                leading: const Icon(Icons.my_location),
                title: Text(_where?.label ?? 'Where are you?'),
                subtitle: const Text('Sample places until maps are connected'),
                onTap: _pickWhere,
              ),
            ]),
          ),
          if (_notice != null)
            Padding(padding: const EdgeInsets.only(top: 12),
                child: Text(_notice!, key: const Key('notice'), style: const TextStyle(color: Palette.danger))),
          const SizedBox(height: 24),
          const Eyebrow('Offers'),
          if (_offers.isEmpty) const Text('No offers right now.', style: TextStyle(color: Palette.muted)),
          for (final o in _offers) _OfferCard(offer: o, now: _now(), busy: _answering.contains(o.offer.id), onAnswer: _answer),
          const SizedBox(height: 24),
          const Eyebrow('Your rides'),
          if (_rides.isEmpty) const Text('No rides yet.', style: TextStyle(color: Palette.muted)),
          for (final r in _rides)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: ListTile(
                  key: Key('drive-${r.id}'),
                  title: Text(r.title),
                  subtitle: Padding(padding: const EdgeInsets.only(top: 6),
                      child: Row(children: [StatusPill(r.status), const SizedBox(width: 8),
                        Expanded(child: Text(TorontoTime.format(r.pickupAt), style: const TextStyle(fontSize: 12)))])),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DriveScreen(rideId: r.id)));
                    _load(quiet: true);
                  },
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({required this.offer, required this.now, required this.busy, required this.onAnswer});
  final OfferView offer;
  final DateTime now;
  final bool busy;
  final void Function(OfferView, bool) onAnswer;
  @override
  Widget build(BuildContext context) {
    final r = offer.ride;
    final left = offer.offer.expiresAt.difference(now);
    final leftText = left.isNegative
        ? 'Expired'
        : left.inMinutes >= 1 ? '${left.inMinutes} min to answer' : '${left.inSeconds} s to answer';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        key: Key('offer-${offer.offer.id}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(r.category.label, style: const TextStyle(fontWeight: FontWeight.w600))),
              Text(leftText, style: const TextStyle(color: Palette.gold, fontSize: 12)),
            ]),
            const SizedBox(height: 8),
            Text(r.title),
            const SizedBox(height: 4),
            Text('Pickup ${TorontoTime.format(r.pickupAt)}', style: const TextStyle(color: Palette.muted, fontSize: 13)),
            const SizedBox(height: 4),
            Text('Fare ${formatCad(r.total)} (before payment is connected, nothing is collected)',
                style: const TextStyle(color: Palette.muted, fontSize: 12)),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: OutlinedButton(key: Key('decline-${offer.offer.id}'),
                  onPressed: busy || left.isNegative ? null : () => onAnswer(offer, false), child: const Text('Decline'))),
              const SizedBox(width: 10),
              Expanded(child: FilledButton(key: Key('accept-${offer.offer.id}'),
                  onPressed: busy || left.isNegative ? null : () => onAnswer(offer, true), child: const Text('Accept'))),
            ]),
          ]),
        ),
      ),
    );
  }
}
