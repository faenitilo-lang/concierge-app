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
