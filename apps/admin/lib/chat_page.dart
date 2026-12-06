import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'app.dart';

/// Chat: the conversations a person at the desk answers. The AI concierge answers first; a conversation comes here
/// when the customer asks for a person, the concierge hands over, or the day's limit of AI answers is reached. A desk
/// reply takes the conversation; handing it back lets the concierge answer again. The database checks every move.
class DeskChatsPage extends StatefulWidget {
  const DeskChatsPage({super.key});
  @override
  State<DeskChatsPage> createState() => _DeskChatsPageState();
}

class _DeskChatsPageState extends State<DeskChatsPage> {
  bool _waiting = true;
  int _round = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Chat'), actions: [
          IconButton(key: const Key('refresh-chats'), tooltip: 'Refresh', icon: const Icon(Icons.refresh),
              onPressed: () => setState(() => _round++)),
        ]),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(children: [
              const Expanded(child: Eyebrow('Conversations')),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Waiting', key: Key('chats-waiting'))),
                  ButtonSegment(value: false, label: Text('All', key: Key('chats-all'))),
                ],
                selected: {_waiting},
                onSelectionChanged: (s) => setState(() => _waiting = s.first),
              ),
            ]),
            const SizedBox(height: 8),
            const StandInNote('The AI concierge answers first. A conversation waits here when the customer asks for a '
                'person, the concierge hands over, or its daily limit is reached.'),
            const SizedBox(height: 8),
            Loader<List<ChatThreadSummary>>(
              key: ValueKey('chats-$_waiting-$_round'),
              load: (api) => api.adminChats(waitingOnly: _waiting),
              builder: (context, list, reload) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (list.isEmpty)
                    Text(_waiting ? 'Nobody is waiting for a person.' : 'No conversations yet.',
                        key: const Key('no-chats')),
                  for (final t in list)
                    Card(
                      key: Key('thread-${t.id}'),
                      child: ListTile(
                        title: Text(t.who, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(threadState(t.withDesk, t.waitingSince), key: Key('thread-state-${t.id}')),
                          if (t.last != null)
                            Text('${t.last!.who.isEmpty ? '' : '${t.last!.who}: '}${t.last!.body}',
                                maxLines: 2, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Palette.muted)),
                        ]),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          await Navigator.of(context)
                              .push(MaterialPageRoute<void>(builder: (_) => DeskChatScreen(threadId: t.id)));
                          await reload();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
}

/// Where a conversation stands, for the desk.
String threadState(bool withDesk, DateTime? waitingSince) {
  if (!withDesk) return 'The concierge is answering';
  if (waitingSince == null) return 'With the desk: answered';
  return 'Waiting for a person since ${TorontoTime.format(waitingSince)}';
}

/// One conversation, with the reply box and the way to hand it back to the concierge.
class DeskChatScreen extends StatefulWidget {
  const DeskChatScreen({super.key, required this.threadId});
  final String threadId;
  @override
  State<DeskChatScreen> createState() => _DeskChatScreenState();
}

class _DeskChatScreenState extends State<DeskChatScreen> {
  DeskChat? _chat;
  ApiException? _loadError;
  String? _error;
  bool _busy = false;
  final _text = TextEditingController();

  /// Kept across retries of the same reply, so a lost answer is never sent twice.
  String _key = const Uuid().v4();
  String _keyFor = '';

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_chat == null && _loadError == null) _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final c = await _api.adminChat(widget.threadId);
      if (mounted) {
        setState(() {
          _chat = c;
          _loadError = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _reply() async {
    final body = _text.text.trim();
    if (_busy || body.isEmpty) return;
    if (body != _keyFor) {
      _keyFor = body;
      _key = const Uuid().v4();
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _api.adminChatReply(widget.threadId, body, _key);
      if (!mounted) return;
      _text.clear();
      _keyFor = '';
      _key = const Uuid().v4();
      await _load();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _release() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _api.adminReleaseChat(widget.threadId);
      await _load();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _chat;
    return Scaffold(
      appBar: AppBar(
        title: Text(c?.who ?? 'Conversation'),
        actions: [
          IconButton(key: const Key('refresh-chat'), tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: c == null
          ? (_loadError != null ? ErrorPanel(_loadError!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Row(children: [
                  Expanded(
                    child: Text(threadState(c.withDesk, c.waitingSince), key: const Key('chat-state'),
                        style: const TextStyle(color: Palette.muted)),
                  ),
                  if (c.withDesk)
                    OutlinedButton(
                      key: const Key('release-chat'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
                      onPressed: _busy ? null : _release,
                      child: const Text('Hand back to the concierge'),
                    ),
                ]),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  children: [
                    if (c.messages.isEmpty) const Text('No messages yet.', key: Key('no-messages')),
                    for (final m in c.messages) _DeskLine(message: m),
                  ],
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                  child: Text(_error!, key: const Key('reply-error'), style: const TextStyle(color: Palette.danger)),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 12, 16),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      key: const Key('desk-reply'),
                      controller: _text,
                      minLines: 1,
                      maxLines: 6,
                      maxLength: 4000,
                      decoration: const InputDecoration(
                          hintText: 'Reply as the desk (the customer sees it in the app)', counterText: ''),
                    ),
                  ),
                  IconButton(
                    key: const Key('desk-send'),
                    tooltip: 'Send',
                    onPressed: _busy ? null : _reply,
                    icon: const Icon(Icons.send),
                  ),
                ]),
              ),
            ]),
    );
  }
}

class _DeskLine extends StatelessWidget {
  const _DeskLine({required this.message});
  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final m = message;
    if (m.sender == ChatSender.system) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(m.body, key: Key('line-${m.id}'), textAlign: TextAlign.center,
            style: const TextStyle(color: Palette.muted, fontSize: 13)),
      );
    }
    final s = m.suggestion;
    return Card(
      color: m.sender == ChatSender.customer ? null : Palette.gold.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${m.sender == ChatSender.customer ? 'Customer' : m.who} · ${TorontoTime.format(m.createdAt)}',
              style: const TextStyle(fontSize: 12, color: Palette.muted, fontWeight: FontWeight.w600)),
          Text(m.body, key: Key('line-${m.id}')),
          if (s != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Offered to the customer: ${s.action}', key: Key('offered-${m.id}'),
                  style: const TextStyle(color: Palette.muted)),
            ),
        ]),
      ),
    );
  }
}
