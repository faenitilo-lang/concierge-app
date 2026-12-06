import 'dart:async';

import 'package:concierge_core/concierge_core.dart';
import 'package:flutter/material.dart';

import 'api.dart';
import 'theme.dart';
import 'widgets.dart';

/// Opens what a notice is about (a ride, a lost property report). Each app passes its own screens.
typedef OpenNotice = Future<void> Function(BuildContext context, Notice notice);

/// The bell in an app bar: how many notices are unread, and the inbox. If they cannot be read the bell shows no
/// count (the inbox says why when opened).
class NoticesBell extends StatefulWidget {
  const NoticesBell({super.key, required this.open, this.refreshEvery});
  final OpenNotice open;

  /// How often the count is read again (null: only when shown and after the inbox closes).
  final Duration? refreshEvery;
  @override
  State<NoticesBell> createState() => _NoticesBellState();
}

class _NoticesBellState extends State<NoticesBell> {
  int _unread = 0;
  bool _started = false;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _count();
      final every = widget.refreshEvery;
      if (every != null) _timer = Timer.periodic(every, (_) => _count());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _count() async {
    try {
      final n = await ApiScope.of(context).myNotices();
      if (mounted) setState(() => _unread = n.unread);
    } on ApiException {
      if (mounted) setState(() => _unread = 0);
    }
  }

  Future<void> _openInbox() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NoticesScreen(open: widget.open)));
    if (mounted) await _count();
  }

  @override
  Widget build(BuildContext context) => IconButton(
        key: const Key('notices-bell'),
        tooltip: _unread == 0 ? 'Notices' : 'Notices, $_unread unread',
        onPressed: _openInbox,
        icon: Badge(
          isLabelVisible: _unread > 0,
          label: Text(_unread > 99 ? '99+' : '$_unread', key: const Key('notices-unread')),
          child: const Icon(Icons.notifications_none),
        ),
      );
}

/// The inbox: the last 90 days, newest first. Opening it marks what it shows as read (the new ones keep their dot
/// while it is open); one arriving meanwhile stays unread.
class NoticesScreen extends StatefulWidget {
  const NoticesScreen({super.key, required this.open});
  final OpenNotice open;
  @override
  State<NoticesScreen> createState() => _NoticesScreenState();
}

class _NoticesScreenState extends State<NoticesScreen> {
  MyNotices? _mine;
  Object? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  Future<void> _load() async {
    final api = ApiScope.of(context);
    try {
      final m = await api.myNotices();
      if (!mounted) return;
      setState(() {
        _mine = m;
        _error = null;
      });
      final newest = m.newestId;
      if (m.unread > 0 && newest != null) {
        try {
          await api.readNotices(newest);
        } on ApiException {
          // They stay unread and are marked next time.
        }
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Widget _tile(Notice n) => ListTile(
        key: Key('notice-${n.id}'),
        contentPadding: EdgeInsets.zero,
        leading: Icon(n.kind == NoticeKind.lost ? Icons.work_outline : Icons.directions_car_outlined),
        title: Text(n.title, style: TextStyle(fontWeight: n.read ? FontWeight.w400 : FontWeight.w600)),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (n.body.isNotEmpty) Text(n.body),
          Text(TorontoTime.format(n.at), style: const TextStyle(fontSize: 12, color: Palette.muted)),
        ]),
        trailing: n.read
            ? null
            : Container(key: Key('notice-new-${n.id}'), width: 8, height: 8,
                decoration: const BoxDecoration(color: Palette.gold, shape: BoxShape.circle)),
        onTap: n.rideId == null && n.lostId == null ? null : () => widget.open(context, n),
      );

  @override
  Widget build(BuildContext context) {
    final m = _mine;
    return Scaffold(
      appBar: AppBar(title: const Text('Notices')),
      body: m == null
          ? (_error != null ? ErrorPanel(_error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(20), children: [
                if (m.notices.isEmpty)
                  const Text('Nothing yet. What happens to your rides shows here.', key: Key('no-notices')),
                for (final n in m.notices) _tile(n),
                const SizedBox(height: 16),
                const Text('Notices are kept for 90 days.', style: TextStyle(color: Palette.muted, fontSize: 12)),
              ]),
            ),
    );
  }
}
