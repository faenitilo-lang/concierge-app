import 'dart:async';

import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../app.dart';
import 'book_screen.dart';
import 'journey_request_screen.dart';
import 'travel_screens.dart';

/// The Concierge tab: one conversation. The AI concierge answers and can prepare a booking, which opens here as a
/// filled-in screen the customer checks and books; a person at the desk answers once asked (or when the concierge
/// hands over). The concierge never books, cancels or pays for anything.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.onBooked, required this.onOpenStays, this.now});
  final VoidCallback onBooked;

  /// Shows the Travel tab with this kind of place (null: every kind).
  final void Function(ListingKind? kind) onOpenStays;
  final DateTime Function()? now;
  @override
  State<ChatScreen> createState() => ChatScreenState();
}

class ChatScreenState extends State<ChatScreen> {
  ChatPage? _page;
  ApiException? _loadError;
  String? _error;
  bool _sending = false, _thinking = false, _loadingOlder = false;
  final _text = TextEditingController();
  final _scroll = ScrollController();
  Timer? _timer;

  /// One key per message: kept across retries of the same text (so a lost answer is never sent twice), renewed
  /// when the text changes or the message is sent.
  String _key = const Uuid().v4();
  String _keyFor = '';

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_page == null && _loadError == null) reload();
    final every = RefreshScope.of(context);
    _timer?.cancel();
    if (every != null) _timer = Timer.periodic(every, (_) => reload(quiet: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> reload({bool quiet = false}) async {
    try {
      final p = await _api.myChat();
      if (!mounted) return;
      final grew = _page == null || p.messages.length != _page!.messages.length ||
          (p.messages.isNotEmpty && p.messages.last.id != _page!.messages.last.id);
      setState(() {
        // Older messages already read stay on screen.
        _page = _keepOlder(p);
        _loadError = null;
      });
      if (grew) _toBottom();
    } on ApiException catch (e) {
      if (mounted && !quiet) setState(() => _loadError = e);
    }
  }

  ChatPage _keepOlder(ChatPage newest) {
    final old = _page;
    if (old == null || newest.messages.isEmpty) return newest;
    final first = newest.messages.first.seq;
    final before = [for (final m in old.messages) if (m.seq < first) m];
    if (before.isEmpty) return newest;
    return ChatPage(withDesk: newest.withDesk, more: old.more, messages: [...before, ...newest.messages]);
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });

  Future<void> _older() async {
    final p = _page;
    if (p == null || p.messages.isEmpty || _loadingOlder) return;
    setState(() => _loadingOlder = true);
    try {
      final older = await _api.myChat(before: p.messages.first.seq);
      if (mounted) setState(() => _page = _page!.withOlder(older));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (_sending || body.isEmpty) return;
    if (body != _keyFor) {
      _keyFor = body;
      _key = const Uuid().v4();
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final r = await _api.sendChat(body, _key);
      if (!mounted) return;
      _text.clear();
      _keyFor = '';
      _key = const Uuid().v4();
      await reload();
      if (!r.withDesk) await _askConcierge();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _askConcierge() async {
    if (!mounted) return;
    setState(() => _thinking = true);
    try {
      await _api.askConcierge();
    } on ApiException {
      if (mounted) {
        setState(() => _error = 'The concierge could not answer just now. Try again, or ask for a person.');
      }
    } finally {
      if (mounted) setState(() => _thinking = false);
    }
    await reload();
  }

  Future<void> _askForPerson() async {
    setState(() => _error = null);
    try {
      await _api.askForPerson();
      await reload();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _open(ChatSuggestion s) async {
    switch (s.kind) {
      case SuggestionKind.ride:
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => BookScreen(onBooked: widget.onBooked, now: widget.now, initial: s.toDraft(), eventId: s.eventId)));
      case SuggestionKind.journey:
        final sent = await Navigator.of(context)
            .push<bool>(MaterialPageRoute(builder: (_) => JourneyRequestScreen(now: widget.now)));
        if (sent == true) widget.onBooked();
      case SuggestionKind.stays:
        widget.onOpenStays(s.listingKind);
      case SuggestionKind.travel:
        await Navigator.of(context).push<bool>(MaterialPageRoute(
            builder: (_) => TravelFormScreen(kind: s.flight ? TravelKind.flight : TravelKind.hotel, now: widget.now)));
    }
  }

  /// The last line is the customer's and nobody has answered it: offer to ask again.
  bool get _unanswered {
    final p = _page;
    return p != null && !p.withDesk && p.messages.isNotEmpty && p.messages.last.sender == ChatSender.customer;
  }

  @override
  Widget build(BuildContext context) {
    final p = _page;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Concierge'),
        actions: [
          if (p != null && !p.withDesk)
            TextButton(key: const Key('ask-person'), onPressed: _askForPerson, child: const Text('Ask for a person')),
        ],
      ),
      body: p == null
          ? (_loadError != null ? ErrorPanel(_loadError!, onRetry: reload) : const Center(child: CircularProgressIndicator()))
          : Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.answeredBy, key: const Key('answered-by'), style: const TextStyle(color: Palette.muted)),
                  if (!p.withDesk)
                    const StandInNote('The concierge is an AI. It prepares bookings for you to check; it never books, '
                        'cancels or pays for anything.'),
                ]),
              ),
              Expanded(
                child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  children: [
                    if (p.more)
                      Center(
                        child: TextButton(key: const Key('older'), onPressed: _loadingOlder ? null : _older,
                            child: Text(_loadingOlder ? 'Loading…' : 'Earlier messages')),
                      ),
                    if (p.messages.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Text('Ask for a car tonight, a ride to a BottlesUp event, a villa, a yacht, a hotel or a '
                            'flight. The concierge prepares it; you check it and book.', key: Key('chat-empty')),
                      ),
                    for (final m in p.messages) _Bubble(message: m, onOpen: _open),
                    if (_thinking)
                      const Padding(padding: EdgeInsets.only(top: 6),
                          child: Text('The concierge is writing…', key: Key('thinking'), style: TextStyle(color: Palette.muted))),
                  ],
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                  child: Text(_error!, key: const Key('chat-error'), style: const TextStyle(color: Palette.danger)),
                ),
              if (_unanswered && !_thinking && !_sending)
                TextButton(key: const Key('ask-again'), onPressed: _askConcierge, child: const Text('Ask the concierge again')),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 8, 10),
                  child: Row(children: [
                    Expanded(
                      child: TextField(
                        key: const Key('chat-input'),
                        controller: _text,
                        minLines: 1,
                        maxLines: 5,
                        maxLength: chatMaxLength,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(hintText: 'Write a message', counterText: ''),
                      ),
                    ),
                    IconButton(
                      key: const Key('chat-send'),
                      tooltip: 'Send',
                      onPressed: _sending || _thinking ? null : _send,
                      icon: const Icon(Icons.arrow_upward),
                    ),
                  ]),
                ),
              ),
            ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, required this.onOpen});
  final ChatMessage message;
  final void Function(ChatSuggestion) onOpen;

  @override
  Widget build(BuildContext context) {
    final m = message;
    if (m.sender == ChatSender.system) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(m.body, key: Key('chat-${m.id}'), textAlign: TextAlign.center,
            style: const TextStyle(color: Palette.muted, fontSize: 13)),
      );
    }
    final mine = m.sender == ChatSender.customer;
    final s = m.suggestion;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Card(
          color: mine ? Palette.gold.withValues(alpha: 0.18) : null,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (!mine)
                Text(m.who, style: const TextStyle(fontSize: 12, color: Palette.muted, fontWeight: FontWeight.w600)),
              Text(m.body, key: Key('chat-${m.id}')),
              if (s != null) ...[
                const SizedBox(height: 8),
                OutlinedButton(key: Key('open-${m.id}'), onPressed: () => onOpen(s), child: Text(s.action)),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
