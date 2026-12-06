import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'theme.dart';
import 'widgets.dart';

/// Where people reach CONCIERGE and read its terms, given at build time:
/// `--dart-define=SUPPORT_EMAIL=... --dart-define=PRIVACY_URL=https://... --dart-define=TERMS_URL=https://...`.
/// What is not given is not shown (never a made-up address).
class SupportConfig {
  const SupportConfig({this.email = '', this.privacyUrl = '', this.termsUrl = ''});
  final String email, privacyUrl, termsUrl;

  static const fromEnvironment = SupportConfig(
    email: String.fromEnvironment('SUPPORT_EMAIL'),
    privacyUrl: String.fromEnvironment('PRIVACY_URL'),
    termsUrl: String.fromEnvironment('TERMS_URL'),
  );

  /// Only a plain email address and https links are shown.
  String? get shownEmail => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email) ? email : null;
  String? get shownPrivacy => _https(privacyUrl);
  String? get shownTerms => _https(termsUrl);
  static String? _https(String u) => Uri.tryParse(u)?.scheme == 'https' && u.length > 8 ? u : null;
}

/// What the apps keep about a person, and why. Kept in step with docs/launch/DATA_COLLECTED.md by a test.
const dataCollected = <(String, String)>[
  ('Name, email address and phone number', 'to sign you in and so the chauffeur, partner or desk can reach you'),
  ('Pickup and drop-off places and times', 'to price, book and carry out your rides and bookings'),
  ("A chauffeur's position while online", 'to offer nearby rides and show a customer where their '
      'chauffeur is; only the latest is kept, and it is removed once the chauffeur is offline and off a ride'),
  ('Bookings, prices, invoices and payments recorded', 'to provide the service and keep the records the law requires'),
  ('Documents a partner uploads (licences, insurance, checks)', 'to check a partner may work; seen only by the desk'),
  ('Your conversation with the concierge and the desk', 'to answer you; the AI concierge reads it to reply'),
  ('Ratings of finished rides, and their comments', 'to keep the service good; the desk reads them, a chauffeur sees '
      "only their average once they have five, and a closed account's comments are removed"),
  ('A note for your chauffeur on a ride (a flight number, the name for the sign)', 'to carry out the ride; the '
      'chauffeur offered it, the one driving it and the desk read it, and closing your account clears it'),
  ('Notices we show you in the app (what happened to your rides and reports)', 'to tell you; kept 90 days, '
      'removed when you close your account'),
  ('Places you save (a name and the place)', 'to offer them first when you book; only you see them, and closing '
      'your account removes them'),
  ("What you say you left in a car, and the chauffeur's and desk's answers", 'to find it and give it back; the '
      'chauffeur who drove sees what was left and your first name only, the desk sees how to reach you both'),
];

/// Privacy, terms and help, for the Account page of either app.
class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key, this.support = SupportConfig.fromEnvironment,
      this.askHere = 'Ask the desk in the Concierge tab of the CONCIERGE app.'});
  final SupportConfig support;

  /// Where to ask when no support address is configured.
  final String askHere;

  @override
  Widget build(BuildContext context) {
    final email = support.shownEmail, privacy = support.shownPrivacy, terms = support.shownTerms;
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy and help')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Eyebrow('What we keep'),
        const SizedBox(height: 8),
        for (final (what, why) in dataCollected)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(what, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(why, style: const TextStyle(color: Palette.muted)),
            ]),
          ),
        const Text('Nothing is sold or used for advertising. You can close your account from the Account page at any '
            'time.'),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            key: const Key('get-my-data'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
            onPressed: () =>
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MyDataScreen())),
            child: const Text('Get a copy of my data'),
          ),
        ),
        if (privacy != null) ...[
          const SizedBox(height: 8),
          SelectableText('Full privacy policy: $privacy', key: const Key('privacy-url')),
        ],
        const SizedBox(height: 24),
        const Eyebrow('Terms'),
        const SizedBox(height: 8),
        terms != null
            ? SelectableText('Terms of service: $terms', key: const Key('terms-url'))
            : const StandInNote('The terms of service are being written. Until they are published, ask the desk '
                'about cancelling, fees and refunds.'),
        const SizedBox(height: 24),
        const Eyebrow('Help'),
        const SizedBox(height: 8),
        if (email != null)
          Row(children: [
            Expanded(child: SelectableText('Write to us: $email', key: const Key('support-email'))),
            IconButton(
              key: const Key('copy-email'),
              tooltip: 'Copy',
              icon: const Icon(Icons.copy),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: email));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied.')));
                }
              },
            ),
          ])
        else
          Text(askHere, key: const Key('support-chat')),
        const SizedBox(height: 8),
        const Text('In an emergency, call 911.', style: TextStyle(fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

/// The signed-in person's name, phone number and sign-in email.
class DetailsScreen extends StatefulWidget {
  const DetailsScreen({super.key, this.note});

  /// Said under the name (the Partner app explains which name customers see).
  final String? note;
  @override
  State<DetailsScreen> createState() => _DetailsScreenState();
}

/// The sentence for an email that cannot be sent, or null when it can be.
String? emailProblem(String typed, String? current) {
  final e = typed.trim();
  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) return 'That email address does not look right.';
  if (current != null && e.toLowerCase() == current.toLowerCase()) return 'That is already your email address.';
  return null;
}

class _DetailsScreenState extends State<DetailsScreen> {
  final _name = TextEditingController(), _phone = TextEditingController(), _email = TextEditingController();
  MyDetails? _details;
  ApiException? _loadError;
  String? _error, _emailError, _emailSent;
  bool _saving = false, _sending = false;

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_details == null && _loadError == null) _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  void _show(MyDetails d) {
    _details = d;
    _name.text = d.name ?? '';
    _phone.text = d.phone ?? '';
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final d = await _api.myDetails();
      if (mounted) setState(() => _show(d));
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final m = ScaffoldMessenger.of(context);
    try {
      final d = await _api.updateMyDetails(_name.text, _phone.text);
      if (!mounted) return;
      setState(() {
        _show(d);
        _saving = false;
      });
      m
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Saved.')));
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _saving = false;
        });
      }
    }
  }

  Future<void> _changeEmail() async {
    if (_sending) return;
    final typed = _email.text.trim();
    final problem = emailProblem(typed, _details?.email);
    setState(() {
      _emailError = problem;
      _emailSent = null;
    });
    if (problem != null) return;
    setState(() => _sending = true);
    try {
      await _api.changeEmail(typed);
      if (!mounted) return;
      setState(() {
        final old = _details?.email ?? 'your current email';
        _emailSent = 'We sent a confirmation link to $typed and one to $old. Your email changes once both are '
            'opened; until then, sign in with $old.';
        _email.clear();
        _sending = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _emailError = e.message;
          _sending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _details;
    return Scaffold(
      appBar: AppBar(title: const Text('Your details')),
      body: d == null
          ? (_loadError != null ? ErrorPanel(_loadError!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : ListView(padding: const EdgeInsets.all(20), children: [
              TextField(key: const Key('details-name'), controller: _name, enabled: !_saving,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Your name')),
              if (widget.note != null)
                Padding(padding: const EdgeInsets.only(top: 6),
                    child: Text(widget.note!, style: const TextStyle(color: Palette.muted))),
              const SizedBox(height: 12),
              TextField(key: const Key('details-phone'), controller: _phone, enabled: !_saving,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Phone (optional)', hintText: '+1 416 555 0100')),
              if (_error != null)
                Padding(padding: const EdgeInsets.only(top: 8),
                    child: Text(_error!, key: const Key('details-error'), style: const TextStyle(color: Palette.danger))),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton(
                  key: const Key('details-save'),
                  style: FilledButton.styleFrom(minimumSize: const Size(96, 40)),
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Save'),
                ),
              ),
              const SizedBox(height: 32),
              const Eyebrow('Sign-in email'),
              const SizedBox(height: 8),
              Text(d.email ?? 'Not known', key: const Key('details-email')),
              const SizedBox(height: 12),
              TextField(key: const Key('new-email'), controller: _email, enabled: !_sending,
                  keyboardType: TextInputType.emailAddress, autocorrect: false,
                  decoration: const InputDecoration(labelText: 'New email address')),
              if (_emailError != null)
                Padding(padding: const EdgeInsets.only(top: 8),
                    child: Text(_emailError!, key: const Key('email-error'),
                        style: const TextStyle(color: Palette.danger))),
              if (_emailSent != null)
                Padding(padding: const EdgeInsets.only(top: 8),
                    child: Text(_emailSent!, key: const Key('email-sent'))),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  key: const Key('change-email'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(96, 40)),
                  onPressed: _sending ? null : _changeEmail,
                  child: Text(_sending ? 'Sending…' : 'Change email'),
                ),
              ),
            ]),
    );
  }
}

/// Everything CONCIERGE keeps about the signed-in person, as text to copy and keep.
class MyDataScreen extends StatefulWidget {
  const MyDataScreen({super.key});
  @override
  State<MyDataScreen> createState() => _MyDataScreenState();
}

class _MyDataScreenState extends State<MyDataScreen> {
  String? _data;
  ApiException? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_data == null && _error == null) _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await ApiScope.of(context).myData();
      if (mounted) setState(() => _data = d);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: AppBar(title: const Text('A copy of my data'), actions: [
        if (d != null)
          IconButton(
            key: const Key('copy-data'),
            tooltip: 'Copy',
            icon: const Icon(Icons.copy),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: d));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied.')));
              }
            },
          ),
      ]),
      body: d == null
          ? (_error != null ? ErrorPanel(_error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : ListView(padding: const EdgeInsets.all(20), children: [
              const Text('Everything CONCIERGE keeps about your account, as of now. Copy it to keep it. Documents you '
                  'uploaded are listed, not included: ask the desk for copies.'),
              const SizedBox(height: 12),
              SelectableText(d, key: const Key('my-data'),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            ]),
    );
  }
}

/// Closing the signed-in person's account. Says first what stops it, then what happens, and asks to confirm.
class CloseAccountScreen extends StatefulWidget {
  const CloseAccountScreen({super.key});
  @override
  State<CloseAccountScreen> createState() => _CloseAccountScreenState();
}

class _CloseAccountScreenState extends State<CloseAccountScreen> {
  List<String>? _blockers;
  ApiException? _loadError;
  String? _error;
  bool _understood = false, _busy = false;

  ConciergeApi get _api => ApiScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_blockers == null && _loadError == null) _load();
  }

  Future<void> _load() async {
    try {
      final b = await _api.closureBlockers();
      if (mounted) {
        setState(() {
          _blockers = b;
          _loadError = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _close() async {
    if (_busy || !_understood) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final nav = Navigator.of(context);
    try {
      await _api.deleteMyAccount();
      // Signed out: the app shows the sign-in once this page is gone.
      nav.popUntil((r) => r.isFirst);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _busy = false;
      });
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = _blockers;
    return Scaffold(
      appBar: AppBar(title: const Text('Close my account')),
      body: b == null
          ? (_loadError != null ? ErrorPanel(_loadError!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
          : ListView(padding: const EdgeInsets.all(20), children: [
              if (b.isNotEmpty) ...[
                const Text('Before you can close your account:', key: Key('close-blocked'),
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                for (final x in b)
                  Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $x', style: const TextStyle(color: Palette.gold))),
              ] else ...[
                const Text('When you close your account:', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                for (final x in closingSentences)
                  Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $x')),
                const SizedBox(height: 8),
                CheckboxListTile(
                  key: const Key('close-understand'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _understood,
                  onChanged: _busy ? null : (v) => setState(() => _understood = v ?? false),
                  title: const Text('I understand this cannot be undone.'),
                ),
                const SizedBox(height: 8),
                FilledButton(
                  key: const Key('close-account'),
                  style: FilledButton.styleFrom(backgroundColor: Palette.danger),
                  onPressed: _understood && !_busy ? _close : null,
                  child: Text(_busy ? 'Closing…' : 'Close my account'),
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_error!, key: const Key('close-error'), style: const TextStyle(color: Palette.danger)),
                ),
            ]),
    );
  }
}

/// What closing an account does (the database's `close_account`).
const closingSentences = [
  'You can no longer sign in with this account.',
  'Your name, phone number and your conversation with the concierge are removed.',
  'Rides, bookings, invoices and payments are kept, as the law requires, no longer with your name.',
  'Unused credit and points are lost. A monthly plan ends; a month still due is not owed.',
  'Requests still waiting are withdrawn, and your places, offers and cars are no longer offered.',
];
