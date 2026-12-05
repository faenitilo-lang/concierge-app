import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'app.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _date(DateTime d) => '${_months[d.month - 1]} ${d.day}, ${d.year}';

/// Opens a link (the browser, in the real app).
typedef UrlOpener = Future<void> Function(Uri url);

/// Applications to drive or provide cars, and every document waiting for review (renewals and cars included).
class PartnersPage extends StatelessWidget {
  const PartnersPage({super.key, required this.openUrl});
  final UrlOpener openUrl;

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Partners'),
            bottom: const TabBar(tabs: [
              Tab(key: Key('tab-applications'), text: 'Applications'),
              Tab(key: Key('tab-documents'), text: 'Documents to review'),
            ]),
          ),
          body: TabBarView(children: [
            Loader<List<ReviewApplication>>(
              load: (api) => api.applications(),
              builder: (context, list, reload) => ListView(padding: const EdgeInsets.all(20), children: [
                if (list.isEmpty) const Text('No applications waiting.'),
                for (final a in list) _ApplicationCard(app: a, reload: reload, openUrl: openUrl),
              ]),
            ),
            Loader<List<ReviewDocument>>(
              load: (api) => api.pendingDocuments(),
              builder: (context, list, reload) => ListView(padding: const EdgeInsets.all(20), children: [
                if (list.isEmpty) const Text('No documents waiting.'),
                for (final d in list)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: DocumentRow(doc: d, reload: reload, openUrl: openUrl,
                          who: [d.ownerName, d.vehicle].whereType<String>().join(' · ')),
                    ),
                  ),
              ]),
            ),
          ]),
        ),
      );
}

/// Asks the desk why (needed to reject or ask for changes). Null when cancelled.
Future<String?> askWhy(BuildContext context, String title, String action) async {
  final note = TextEditingController();
  final r = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 420,
        child: TextField(key: const Key('review-note'), controller: note, maxLines: 3, autofocus: true,
            decoration: const InputDecoration(labelText: 'What they need to know (they see this)')),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(key: const Key('confirm-note'), onPressed: () => Navigator.pop(c, note.text), child: Text(action)),
      ],
    ),
  );
  return r;
}

Future<void> _open(BuildContext context, ReviewDocument d, UrlOpener openUrl) =>
    runAction(context, () async => openUrl(Uri.parse(await ApiScope.of(context).documentUrl(d.filePath))));

/// One uploaded document: what it is, its expiry, View, and Approve / Reject while it waits.
class DocumentRow extends StatelessWidget {
  const DocumentRow({super.key, required this.doc, required this.reload, required this.openUrl, this.who = ''});
  final ReviewDocument doc;
  final Future<void> Function() reload;
  final UrlOpener openUrl;
  final String who;

  @override
  Widget build(BuildContext context) {
    final api = ApiScope.of(context);
    final waiting = doc.status == 'pending';
    return Row(key: Key('document-${doc.id}'), children: [
      Icon(doc.isPdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined, color: Palette.muted),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(doc.label, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (who.isNotEmpty) Text(who, style: const TextStyle(fontSize: 13)),
          Text(
              'Expires ${_date(doc.expiresOn)} · ${switch (doc.status) {
                'pending' => 'waiting for review',
                'approved' => 'approved',
                'rejected' => 'not accepted${doc.reviewNote == null ? '' : ': ${doc.reviewNote}'}',
                _ => doc.status,
              }}',
              style: const TextStyle(color: Palette.muted, fontSize: 13)),
        ]),
      ),
      TextButton(key: Key('view-${doc.id}'), onPressed: () => _open(context, doc, openUrl), child: const Text('View')),
      if (waiting) ...[
        TextButton(
          key: Key('reject-doc-${doc.id}'),
          onPressed: () async {
            final note = await askWhy(context, 'Not accepted: ${doc.label}', 'Send');
            if (note == null || !context.mounted) return;
            await runAction(context, () async {
              await api.reviewDocument(doc.id, false, note: note);
              await reload();
            }, done: 'Sent back.');
          },
          child: const Text('Reject'),
        ),
        FilledButton(
          key: Key('approve-doc-${doc.id}'),
          style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
          onPressed: () => runAction(context, () async {
            await api.reviewDocument(doc.id, true);
            await reload();
          }, done: 'Approved.'),
          child: const Text('Approve'),
        ),
      ],
    ]);
  }
}

class _ApplicationCard extends StatelessWidget {
  const _ApplicationCard({required this.app, required this.reload, required this.openUrl});
  final ReviewApplication app;
  final Future<void> Function() reload;
  final UrlOpener openUrl;

  Future<void> _decide(BuildContext context, String decision) async {
    final api = ApiScope.of(context);
    String? note;
    if (decision != 'approve') {
      note = await askWhy(context, decision == 'reject' ? 'Not approved' : 'Ask for changes',
          decision == 'reject' ? 'Reject' : 'Send');
      if (note == null || !context.mounted) return;
    }
    await runAction(context, () async {
      await api.reviewApplication(app.id, decision, note: note);
      await reload();
    }, done: switch (decision) { 'approve' => 'Approved.', 'reject' => 'Rejected.', _ => 'Changes asked for.' });
  }

  @override
  Widget build(BuildContext context) => Card(
        key: Key('application-${app.id}'),
        margin: const EdgeInsets.only(bottom: 14),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text('${app.displayName} · ${app.kind.label}',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
              ),
              Text(app.status.label, style: const TextStyle(color: Palette.muted)),
            ]),
            const SizedBox(height: 4),
            Text([app.companyName, app.email, app.phone].whereType<String>().join(' · ')),
            if (app.status == ApplicationStatus.changesRequested && app.reviewNote != null)
              Text('Asked: ${app.reviewNote}', style: const TextStyle(color: Palette.muted)),
            const SizedBox(height: 8),
            Text(app.missing.isEmpty ? 'Every required document is approved.' : 'Still needed: ${app.missing.join(', ')}',
                key: Key('missing-${app.id}'),
                style: TextStyle(color: app.missing.isEmpty ? Palette.ok : Palette.gold)),
            const Divider(height: 24),
            if (app.documents.isEmpty) const Text('No documents uploaded yet.', style: TextStyle(color: Palette.muted)),
            for (final d in app.documents)
              Padding(padding: const EdgeInsets.only(bottom: 8),
                  child: DocumentRow(doc: d, reload: reload, openUrl: openUrl)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              OutlinedButton(key: Key('reject-${app.id}'), onPressed: () => _decide(context, 'reject'),
                  child: const Text('Reject')),
              OutlinedButton(key: Key('changes-${app.id}'), onPressed: () => _decide(context, 'changes'),
                  child: const Text('Ask for changes')),
              FilledButton(
                key: Key('approve-${app.id}'),
                // The database refuses while documents are missing; the button says so before it is pressed.
                onPressed: app.missing.isEmpty ? () => _decide(context, 'approve') : null,
                child: const Text('Approve'),
              ),
            ]),
          ]),
        ),
      );
}
