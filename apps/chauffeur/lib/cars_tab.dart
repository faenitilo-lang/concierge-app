import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

/// Who drives a car, in a sentence.
String driverLine(PartnerVehicle v) {
  if (v.driverIsMe) return 'You drive it';
  if (v.driverName != null) return 'Driven by ${v.driverName}';
  if (v.invitedName != null) return 'Waiting for ${v.invitedName} to answer';
  return 'No driver yet';
}

/// An owner's cars: add or change one (until the desk approves it), invite a chauffeur, end a pairing.
class CarsTab extends StatefulWidget {
  const CarsTab({super.key, required this.status, required this.onChanged});
  final PartnerStatus status;
  final Future<void> Function() onChanged;
  @override
  State<CarsTab> createState() => _CarsTabState();
}

class _CarsTabState extends State<CarsTab> {
  String? _notice;
  final _busy = <String>{};

  ConciergeApi get _api => ApiScope.of(context);

  Future<void> _edit([PartnerVehicle? car]) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => CarFormScreen(car: car)));
    if (saved == true) await widget.onChanged();
  }

  Future<void> _run(String id, Future<void> Function() call, String done) async {
    if (_busy.contains(id)) return;
    setState(() {
      _busy.add(id);
      _notice = null;
    });
    try {
      await call();
      if (mounted) setState(() => _notice = done);
      await widget.onChanged();
    } on ApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _invite(PartnerVehicle car) async {
    final email = TextEditingController();
    final sent = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Invite a chauffeur'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('The email they sign in to CONCIERGE with. They must already be an approved chauffeur.'),
          TextField(key: const Key('driver-email'), controller: email, keyboardType: TextInputType.emailAddress,
              autofocus: true, decoration: const InputDecoration(labelText: 'Email')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(key: const Key('send-invite'), onPressed: () => Navigator.pop(c, email.text), child: const Text('Invite')),
        ],
      ),
    );
    if (sent == null || sent.trim().isEmpty) return;
    await _run(car.id, () => _api.inviteDriver(car.id, sent), 'Invitation sent. They answer in their app.');
  }

  Future<void> _end(PartnerVehicle car) async {
    final invited = car.invitedName != null;
    if (!invited) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Stop this pairing?'),
          content: Text('${car.driverIsMe ? 'You' : car.driverName} will no longer drive ${car.line}. '
              'Not possible while the car has a ride booked.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
            FilledButton(key: const Key('confirm-end'), onPressed: () => Navigator.pop(c, true), child: const Text('Stop')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _run(car.id, () => _api.endPairing(car.id), invited ? 'Invitation cancelled.' : 'Pairing stopped.');
  }

  @override
  Widget build(BuildContext context) {
    final cars = widget.status.vehicles;
    return RefreshIndicator(
      onRefresh: widget.onChanged,
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 32), children: [
        if (_notice != null)
          Padding(padding: const EdgeInsets.only(bottom: 12),
              child: Text(_notice!, key: const Key('cars-notice'), style: const TextStyle(color: Palette.gold))),
        if (cars.isEmpty) const Text('No cars yet.', style: TextStyle(color: Palette.muted)),
        for (final car in cars)
          Card(
            key: Key('car-${car.id}'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${car.year} ${car.make} ${car.model}', style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text('${car.colour} · ${car.plate} · ${car.category.label}', style: const TextStyle(color: Palette.muted)),
                const SizedBox(height: 8),
                Text(car.approved ? 'Approved by the desk' : 'Waiting for the desk (documents first)',
                    style: TextStyle(color: car.approved ? Palette.ok : Palette.gold, fontSize: 13)),
                Text(driverLine(car), style: const TextStyle(fontSize: 13)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  if (!car.approved)
                    OutlinedButton(key: Key('edit-${car.id}'), onPressed: () => _edit(car), child: const Text('Change')),
                  if (car.driverName == null && car.invitedName == null)
                    OutlinedButton(key: Key('invite-${car.id}'),
                        onPressed: _busy.contains(car.id) ? null : () => _invite(car), child: const Text('Invite a chauffeur')),
                  if (car.driverName != null || car.invitedName != null)
                    OutlinedButton(key: Key('end-${car.id}'),
                        onPressed: _busy.contains(car.id) ? null : () => _end(car),
                        child: Text(car.invitedName != null ? 'Cancel the invitation' : 'Stop the pairing')),
                ]),
              ]),
            ),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(key: const Key('add-car'), onPressed: () => _edit(), icon: const Icon(Icons.add),
            label: const Text('Add a car')),
        const SizedBox(height: 8),
        const Text('Each car needs its registration, commercial insurance and safety inspection (Documents tab) '
            'before the desk approves it.', style: TextStyle(color: Palette.muted, fontSize: 12)),
      ]),
    );
  }
}

/// Add a car or change one the desk has not approved yet.
class CarFormScreen extends StatefulWidget {
  const CarFormScreen({super.key, this.car});
  final PartnerVehicle? car;
  @override
  State<CarFormScreen> createState() => _CarFormScreenState();
}

class _CarFormScreenState extends State<CarFormScreen> {
  late Category _category = widget.car?.category ?? Category.blackSuv;
  late final _make = TextEditingController(text: widget.car?.make);
  late final _model = TextEditingController(text: widget.car?.model);
  late final _colour = TextEditingController(text: widget.car?.colour);
  late final _plate = TextEditingController(text: widget.car?.plate);
  late final _year = TextEditingController(text: widget.car?.year.toString());
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_make, _model, _colour, _plate, _year]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final year = int.tryParse(_year.text.trim());
    if (year == null) return setState(() => _error = 'Enter the car\'s model year.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ApiScope.of(context).partnerSaveVehicle({
        if (widget.car != null) 'id': widget.car!.id,
        'category': _category.db,
        'make': _make.text.trim(),
        'model': _model.text.trim(),
        'colour': _colour.text.trim(),
        'plate': _plate.text.trim(),
        'year': year,
      });
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.car == null ? 'Add a car' : 'Change the car')),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
          DropdownButtonFormField<Category>(
            key: const Key('car-category'),
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Class'),
            items: [for (final c in Category.values) DropdownMenuItem(value: c, child: Text(c.label))],
            onChanged: (c) => setState(() => _category = c ?? _category),
          ),
          Padding(padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Text(_category.examples, style: const TextStyle(color: Palette.muted, fontSize: 12))),
          TextField(key: const Key('car-make'), controller: _make, decoration: const InputDecoration(labelText: 'Make')),
          TextField(key: const Key('car-model'), controller: _model, decoration: const InputDecoration(labelText: 'Model')),
          TextField(key: const Key('car-colour'), controller: _colour, decoration: const InputDecoration(labelText: 'Colour')),
          TextField(key: const Key('car-plate'), controller: _plate, textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Plate')),
          TextField(key: const Key('car-year'), controller: _year, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Model year')),
          if (_error != null)
            Padding(padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, key: const Key('car-error'), style: const TextStyle(color: Palette.danger))),
          const SizedBox(height: 20),
          FilledButton(key: const Key('save-car'), onPressed: _busy ? null : _save,
              child: Text(_busy ? 'Saving…' : 'Save')),
        ]),
      );
}
