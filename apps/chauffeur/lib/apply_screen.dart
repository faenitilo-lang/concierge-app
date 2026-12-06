import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// Apply to drive, to provide cars, or to offer services with rides. Sending again before the desk answers changes the same application.
class ApplyScreen extends StatefulWidget {
  const ApplyScreen({super.key, this.previous, required this.approved, this.onSent, this.actions = const []});

  /// The application being changed (prefills the form).
  final PartnerApplication? previous;

  /// Kinds already approved (not offered again).
  final Set<PartnerKind> approved;

  /// Called after sending when this is the home screen; otherwise the screen closes with true.
  final Future<void> Function()? onSent;
  final List<Widget> actions;

  @override
  State<ApplyScreen> createState() => _ApplyScreenState();
}

class _ApplyScreenState extends State<ApplyScreen> {
  PartnerKind? _kind;
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _company = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final p = widget.previous;
    if (p != null) {
      _kind = p.kind;
      _name.text = p.displayName;
      _phone.text = p.phone;
      _company.text = p.companyName ?? '';
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _company.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    final problem = applicationProblem(_kind, _name.text, _phone.text, _company.text);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ApiScope.of(context)
          .apply(_kind!, _name.text, _phone.text, _company.text.trim().isNotEmpty && _hasCompany ? _company.text : null);
      if (!mounted) return;
      final onSent = widget.onSent;
      if (onSent != null) {
        await onSent();
      } else {
        Navigator.of(context).pop(true);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _hasCompany => _kind == PartnerKind.fleet || _kind == PartnerKind.services || _kind == PartnerKind.host;

  @override
  Widget build(BuildContext context) {
    final kinds = [for (final k in PartnerKind.values) if (!widget.approved.contains(k)) k];
    return Scaffold(
      appBar: AppBar(title: Text(widget.previous == null ? 'Work with CONCIERGE' : 'Your application'),
          actions: widget.actions),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        const Text('How do you want to work with us?', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        const Text('The desk reviews every application and your documents before you can take rides or bookings.',
            style: TextStyle(color: Palette.muted)),
        const SizedBox(height: 16),
        RadioGroup<PartnerKind>(
          groupValue: _kind,
          onChanged: (k) => setState(() => _kind = k),
          child: Column(children: [
            for (final k in kinds)
              RadioListTile<PartnerKind>(
                key: Key('kind-${k.db}'),
                value: k,
                title: Text(k.label),
                subtitle: Text(k.line),
              ),
          ]),
        ),
        const SizedBox(height: 12),
        TextField(key: const Key('display-name'), controller: _name, maxLength: 60,
            decoration: const InputDecoration(labelText: 'Name customers will see')),
        TextField(key: const Key('phone'), controller: _phone, keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Phone the desk can reach you on')),
        if (_hasCompany)
          TextField(key: const Key('company'), controller: _company, maxLength: 120,
              decoration: InputDecoration(
                  labelText: _kind == PartnerKind.fleet ? 'Company name' : 'Business name (optional)')),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, key: const Key('apply-error'), style: const TextStyle(color: Palette.danger))),
        const SizedBox(height: 20),
        FilledButton(key: const Key('send-application'), onPressed: _busy ? null : _send,
            child: Text(_busy ? 'Sending…' : 'Send to the desk')),
      ]),
    );
  }
}
