import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// The customer's note for the chauffeur on a ride's page: what it says, and Add or Change until the ride starts
/// (blank removes it). The chauffeur offered the ride, the one driving it and the desk read it.
class RideNoteSection extends StatefulWidget {
  const RideNoteSection({super.key, required this.ride, required this.reload});
  final RideDetail ride;
  final Future<void> Function() reload;
  @override
  State<RideNoteSection> createState() => _RideNoteSectionState();
}

class _RideNoteSectionState extends State<RideNoteSection> {
  bool _busy = false;
  String? _notice;
  bool _failed = false;

  Future<String?> _ask(String? current) {
    final text = TextEditingController(text: current ?? '');
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Note for the chauffeur'),
        content: TextField(
          key: const Key('note-text'),
          controller: text,
          autofocus: true,
          maxLength: rideNoteMax,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(hintText: 'Flight number, name for the sign, child seat'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Back')),
          FilledButton(key: const Key('save-note'), onPressed: () => Navigator.pop(c, text.text), child: const Text('Save')),
        ],
      ),
    );
  }

  Future<void> _change() async {
    final summary = widget.ride.summary;
    final v = await _ask(summary.note);
    if (v == null || !mounted) return;
    final problem = rideNoteProblem(v);
    if (problem != null) {
      return setState(() {
        _notice = problem;
        _failed = true;
      });
    }
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final already = await ApiScope.of(context).setRideNote(summary.id, v.trim().isEmpty ? null : v.trim());
      _failed = false;
      _notice = already
          ? 'Nothing changed.'
          : v.trim().isEmpty
              ? 'Note removed.'
              : 'Saved. Your chauffeur sees it.';
      await widget.reload();
    } on ApiException catch (e) {
      _failed = true;
      _notice = e.message;
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.ride.summary;
    final open = noteChangeable(s.status);
    if (s.note == null && !open) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Eyebrow('Note for the chauffeur'),
        Text(s.note ?? 'No note. Add a flight number, the name for the sign or a child seat.',
            key: const Key('ride-note-text'), style: s.note == null ? const TextStyle(color: Palette.muted) : null),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_notice!, key: const Key('note-notice'),
                style: TextStyle(color: _failed ? Palette.danger : Palette.ok)),
          ),
        if (open)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('change-note'),
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: _busy ? null : _change,
              child: Text(_busy ? 'Saving…' : s.note == null ? 'Add a note' : 'Change the note'),
            ),
          ),
      ]),
    );
  }
}
