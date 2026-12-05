import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';

/// Chauffeurs and their cars: add, approve or suspend.
class ChauffeursPage extends StatelessWidget {
  const ChauffeursPage({super.key});
  @override
  Widget build(BuildContext context) => Loader<List<ChauffeurAdmin>>(
        load: (api) => api.chauffeurs(),
        builder: (context, list, reload) => Scaffold(
          appBar: AppBar(title: const Text('Chauffeurs'), actions: [
            TextButton.icon(key: const Key('add-chauffeur'), onPressed: () => _add(context, reload),
                icon: const Icon(Icons.person_add_alt), label: const Text('Add a chauffeur')),
            const SizedBox(width: 12),
          ]),
          body: ListView(padding: const EdgeInsets.all(20), children: [
            const StandInNote('Chauffeurs normally apply in the Partner app and are approved under Partners once their documents are checked. '
                'Adding one here by email is for people the desk vouches for; they still need approved documents to go online.'),
            const SizedBox(height: 16),
            if (list.isEmpty) const Text('No chauffeurs yet.'),
            for (final c in list)
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16))),
                      Text(c.online ? 'Online' : 'Offline', style: const TextStyle(color: Palette.muted)),
                    ]),
                    SwitchListTile(
                      key: Key('approve-${c.id}'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Approved to drive'),
                      value: c.approved,
                      onChanged: (v) => runAction(context, () async {
                        await ApiScope.of(context).approveChauffeur(c.id, v);
                        await reload();
                      }),
                    ),
                    if (c.vehicleId == null)
                      OutlinedButton(key: Key('add-car-${c.id}'), onPressed: () => _addCar(context, c, reload),
                          child: const Text('Add their car'))
                    else
                      SwitchListTile(
                        key: Key('approve-car-${c.vehicleId}'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(c.vehicleLine ?? ''),
                        subtitle: Text('${c.vehicleCategory?.label ?? 'Unknown class'} · car approved'),
                        value: c.vehicleApproved,
                        onChanged: (v) => runAction(context, () async {
                          await ApiScope.of(context).approveVehicle(c.vehicleId!, v);
                          await reload();
                        }),
                      ),
                  ]),
                ),
              ),
          ]),
        ),
      );

  Future<void> _add(BuildContext context, Future<void> Function() reload) async {
    final email = TextEditingController(), name = TextEditingController();
    final api = ApiScope.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Add a chauffeur'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(key: const Key('chauffeur-email'), controller: email, decoration: const InputDecoration(labelText: 'Their account email')),
          const SizedBox(height: 10),
          TextField(key: const Key('chauffeur-name'), controller: name, decoration: const InputDecoration(labelText: 'Name shown to customers')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(key: const Key('confirm-add'), onPressed: () => Navigator.pop(c, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await runAction(context, () async {
      final p = await api.findPerson(email.text.trim());
      if (p == null) throw const ApiException('Nobody has signed up with that email yet.');
      await api.makeChauffeur(p.id, name.text.trim());
      await reload();
    }, done: 'Added. Approve them and their car before they can go online.');
  }

  Future<void> _addCar(BuildContext context, ChauffeurAdmin c, Future<void> Function() reload) async {
    final api = ApiScope.of(context);
    final fields = {for (final k in ['Make', 'Model', 'Colour', 'Plate']) k: TextEditingController()};
    var category = Category.blackSuv;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dc) => StatefulBuilder(
        builder: (dc, set) => AlertDialog(
          title: Text('${c.name}\'s car'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<Category>(
              initialValue: category,
              decoration: const InputDecoration(labelText: 'Class'),
              items: [for (final k in Category.values) DropdownMenuItem(value: k, child: Text(k.label))],
              onChanged: (v) => set(() => category = v ?? category),
            ),
            for (final e in fields.entries)
              Padding(padding: const EdgeInsets.only(top: 10), child: TextField(key: Key('car-${e.key}'),
                  controller: e.value, decoration: InputDecoration(labelText: e.key))),
            Padding(padding: const EdgeInsets.only(top: 10),
                child: Text('Seats ${category.seats} · bags ${category.bags} (the class standard)',
                    style: const TextStyle(color: Palette.muted))),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dc, false), child: const Text('Cancel')),
            FilledButton(key: const Key('confirm-car'), onPressed: () => Navigator.pop(dc, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    await runAction(context, () async {
      if (fields.values.any((f) => f.text.trim().isEmpty)) throw const ApiException('Fill in every field.');
      await api.saveVehicle({
        'chauffeur_id': c.id,
        'category': category.db,
        'make': fields['Make']!.text.trim(),
        'model': fields['Model']!.text.trim(),
        'colour': fields['Colour']!.text.trim(),
        'plate': fields['Plate']!.text.trim(),
        'seats': category.seats,
        'bags': category.bags,
      });
      await reload();
    }, done: 'Car saved. Approve it once checked.');
  }
}
