import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// Something a customer left in the car after a ride this chauffeur drove: look, then say found (and where it is
/// now) or not found. The desk arranges the return; the customer's phone and email are never shown here.
class LostItemsScreen extends StatefulWidget {
  const LostItemsScreen({super.key});
  @override
  State<LostItemsScreen> createState() => _LostItemsScreenState();
}

class _LostItemsScreenState extends State<LostItemsScreen> {
  List<LostItem>? _items;
  Object? _error;
  String? _notice;
  final _busy = <String>{};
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
    try {
      final items = await ApiScope.of(context).lostItemsForMe();
      if (mounted) {
        setState(() {
          _items = items;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _answer(LostItem x, bool found) async {
    if (_busy.contains(x.id)) return;
    final text = TextEditingController(text: found ? x.chauffeurNote ?? '' : '');
    final note = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(found ? 'Where is it now?' : 'Not in the car?'),
        content: TextField(
          key: const Key('lost-note'),
          controller: text,
          maxLength: lostTextMax,
          decoration: InputDecoration(
              labelText: found ? 'For example: in my glovebox, at home' : 'Anything to add (optional; the desk sees it)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Back')),
          FilledButton(key: const Key('confirm-lost-answer'), onPressed: () => Navigator.pop(c, text.text),
              child: Text(found ? 'Found it' : 'Not found')),
        ],
      ),
    );
    if (note == null || !mounted) return;
    final problem = lostAnswerProblem(found, note);
    if (problem != null) return setState(() => _notice = problem);
    setState(() {
      _busy.add(x.id);
      _notice = null;
    });
    try {
      await ApiScope.of(context).answerLostItem(x.id, found, note: note.trim().isEmpty ? null : note.trim());
      if (mounted) {
        setState(() => _notice = found ? 'Thank you. The desk arranges the return.' : 'Thank you. The desk tells the customer.');
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(x.id));
      await _load();
    }
  }

  Widget _card(LostItem x) {
    final busy = _busy.contains(x.id);
    return Card(
      key: Key('lost-${x.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(x.description, style: const TextStyle(fontWeight: FontWeight.w600))),
            Text(x.status.label, key: Key('lost-status-${x.id}'), style: const TextStyle(color: Palette.muted)),
          ]),
          Text('${x.customerFirstName ?? 'A customer'} · ${x.title} · ${TorontoTime.format(x.pickupAt)}',
              key: Key('lost-ride-${x.id}'), style: const TextStyle(color: Palette.muted, fontSize: 13)),
          if (x.chauffeurNote != null)
            Padding(padding: const EdgeInsets.only(top: 6),
                child: Text('You said: ${x.chauffeurNote}', key: Key('lost-said-${x.id}'))),
          if (x.deskNote != null)
            Padding(padding: const EdgeInsets.only(top: 6),
                child: Text('The desk: ${x.deskNote}', key: Key('lost-desk-${x.id}'))),
          if (x.open) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton(
                key: Key('found-${x.id}'),
                onPressed: busy ? null : () => _answer(x, true),
                child: Text(x.status == LostStatus.found ? 'Change where it is' : 'Found it'),
              ),
              if (x.status != LostStatus.notFound)
                OutlinedButton(
                  key: Key('not-found-${x.id}'),
                  onPressed: busy ? null : () => _answer(x, false),
                  child: const Text('Not in the car'),
                ),
            ]),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Lost property')),
      body: items == null
          ? (_error != null ? ErrorPanel(_error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(20), children: [
                const Text('Look in the car, then answer. You can change your answer until the desk closes the report.',
                    style: TextStyle(color: Palette.muted)),
                const SizedBox(height: 12),
                if (_notice != null)
                  Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_notice!, key: const Key('lost-notice'))),
                if (items.isEmpty)
                  const Text('Nothing to look for. If a customer leaves something in your car, it shows here.',
                      key: Key('no-lost'))
                else
                  for (final x in items) _card(x),
              ]),
            ),
    );
  }
}
