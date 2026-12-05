import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'pickers.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String shortDate(DateTime d) => '${_months[d.month - 1]} ${d.day}, ${d.year}';

/// What one document's line says: its state, and the expiry when there is one.
String documentLine(DocumentStatus d, DateTime today) {
  final until = d.expiresOn == null ? '' : shortDate(d.expiresOn!);
  return switch (d.state) {
    DocState.approved when d.renewalPending => 'Approved until $until · the new one is waiting for review',
    DocState.approved when d.expiresSoon(today) => 'Expires soon: $until. Upload the new one.',
    DocState.approved => 'Approved until $until',
    DocState.pending => 'Waiting for review',
    DocState.rejected => 'Not accepted: ${d.note ?? 'upload it again.'}',
    DocState.expired => 'Expired on $until. Upload a current one.',
    DocState.missing => 'Missing',
  };
}

/// The person's documents, and each owned car's. Every one has an expiry; the desk reviews each upload.
class DocumentsTab extends StatelessWidget {
  const DocumentsTab({super.key, required this.status, required this.onChanged, this.pickers = const Pickers(), this.now});
  final PartnerStatus status;
  final Future<void> Function() onChanged;
  final Pickers pickers;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    final today = TorontoTime.today((now ?? DateTime.now)());
    Future<void> upload(DocumentStatus d, {PartnerVehicle? car}) async {
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
          builder: (_) => UploadDocumentScreen(document: d, car: car, pickers: pickers, today: today)));
      if (saved == true) await onChanged();
    }

    Widget card(DocumentStatus d, {PartnerVehicle? car}) {
      final ok = d.state == DocState.approved && !d.expiresSoon(today);
      final canUpload = d.state != DocState.pending && !d.renewalPending;
      return Card(
        key: Key('doc-${d.docType}${car == null ? '' : '-${car.id}'}'),
        child: ListTile(
          leading: Icon(ok ? Icons.verified_outlined : Icons.error_outline,
              color: ok ? Palette.ok : (d.state == DocState.pending ? Palette.muted : Palette.gold)),
          title: Text(d.label),
          subtitle: Text(documentLine(d, today)),
          trailing: canUpload
              ? TextButton(
                  key: Key('upload-${d.docType}${car == null ? '' : '-${car.id}'}'),
                  onPressed: () => upload(d, car: car),
                  child: Text(d.state == DocState.approved ? 'Renew' : 'Upload'))
              : null,
        ),
      );
    }

    final personal = status.personal;
    return RefreshIndicator(
      onRefresh: onChanged,
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 32), children: [
        const Eyebrow('About you'),
        if (personal.isEmpty)
          const Text('No documents are needed from you yet.', style: TextStyle(color: Palette.muted)),
        for (final d in personal) card(d),
        for (final car in status.vehicles) ...[
          const SizedBox(height: 20),
          Eyebrow(car.line),
          for (final d in status.forVehicle(car.id)) card(d, car: car),
        ],
        const SizedBox(height: 16),
        const Text('Photos or PDFs, under 10 MB. Only you and the CONCIERGE desk can see them.',
            style: TextStyle(color: Palette.muted, fontSize: 12)),
      ]),
    );
  }
}

/// Choose the file, give its expiry date, send. The uploaded file is kept while the screen is open, so a failed save
/// is retried without uploading it again; choosing another file starts over.
class UploadDocumentScreen extends StatefulWidget {
  const UploadDocumentScreen({super.key, required this.document, this.car, required this.pickers, required this.today});
  final DocumentStatus document;
  final PartnerVehicle? car;
  final Pickers pickers;
  final DateTime today;
  @override
  State<UploadDocumentScreen> createState() => _UploadDocumentScreenState();
}

class _UploadDocumentScreenState extends State<UploadDocumentScreen> {
  PickedFile? _file;
  String? _uploadedPath;
  DateTime? _expires;
  String? _error;
  bool _busy = false;

  Future<void> _choose() async {
    final f = await widget.pickers.file();
    if (f == null || !mounted) return;
    setState(() {
      _file = f;
      _uploadedPath = null;
      _error = documentFileProblem(f.name, f.bytes.length);
    });
  }

  Future<void> _chooseDate() async {
    final d = await widget.pickers.date(context, widget.today);
    if (d != null && mounted) setState(() => _expires = d);
  }

  Future<void> _save() async {
    if (_busy) return;
    final f = _file;
    if (f == null) return setState(() => _error = 'Choose the file first.');
    final problem = documentFileProblem(f.name, f.bytes.length);
    if (problem != null) return setState(() => _error = problem);
    final expires = _expires;
    if (expires == null) return setState(() => _error = 'Enter the expiry date shown on the document.');
    setState(() {
      _busy = true;
      _error = null;
    });
    final api = ApiScope.of(context);
    try {
      final path = _uploadedPath ??= await api.uploadDocumentFile(f.bytes, documentExtension(f.name)!);
      await api.addDocument(widget.document.docType, path, expires, vehicleId: widget.car?.id);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      // The database did not find the file: upload it again on the next try.
      if (e.message == 'The file was not uploaded. Try again.') _uploadedPath = null;
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = _file;
    return Scaffold(
      appBar: AppBar(title: Text(widget.document.label)),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        if (widget.car != null) Text('For ${widget.car!.line}', style: const TextStyle(color: Palette.muted)),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            key: const Key('choose-file'),
            leading: const Icon(Icons.attach_file),
            title: Text(f?.name ?? 'Choose a photo or PDF'),
            subtitle: Text(f == null ? 'JPG, PNG or PDF, under 10 MB' : '${(f.bytes.length / 1024).ceil()} KB'),
            onTap: _busy ? null : _choose,
          ),
        ),
        Card(
          child: ListTile(
            key: const Key('choose-expiry'),
            leading: const Icon(Icons.event),
            title: Text(_expires == null ? 'Expiry date' : 'Expires ${shortDate(_expires!)}'),
            subtitle: const Text('As printed on the document'),
            onTap: _busy ? null : _chooseDate,
          ),
        ),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, key: const Key('upload-error'), style: const TextStyle(color: Palette.danger))),
        const SizedBox(height: 20),
        FilledButton(key: const Key('send-document'), onPressed: _busy ? null : _save,
            child: Text(_busy ? 'Sending…' : 'Send for review')),
      ]),
    );
  }
}
