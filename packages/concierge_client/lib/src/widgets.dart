import 'package:concierge_core/concierge_core.dart';
import 'package:flutter/material.dart';

import 'api.dart';
import 'theme.dart';

/// The wordmark.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 22});
  final double size;
  @override
  Widget build(BuildContext context) => Text('CONCIERGE',
      style: TextStyle(fontFamily: 'serif', fontSize: size, letterSpacing: size * 0.28, fontWeight: FontWeight.w500));
}

/// A small label above a section.
class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text.toUpperCase(), style: const TextStyle(fontSize: 11, letterSpacing: 1.6, color: Palette.muted)),
      );
}

/// A status as words, coloured by what it means. Only a completed ride is green.
class StatusPill extends StatelessWidget {
  const StatusPill(this.status, {super.key, this.chauffeurSide = false});
  final RideStatus status;
  final bool chauffeurSide;
  @override
  Widget build(BuildContext context) {
    final c = switch (status) {
      RideStatus.completed => Palette.ok,
      RideStatus.cancelled || RideStatus.noDriver => Palette.danger,
      _ => Palette.gold,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(99), border: Border.all(color: c)),
      child: Text(status.label, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

/// The lines of a price, as the database sent them, and the total.
class PriceLines extends StatelessWidget {
  const PriceLines({super.key, required this.lines, required this.total, this.totalLabel = 'Total'});
  final List<FareLine> lines;
  final Minor total;
  final String totalLabel;
  @override
  Widget build(BuildContext context) => Column(children: [
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(l.label, style: const TextStyle(color: Palette.muted))),
              const SizedBox(width: 12),
              Text(formatCad(l.amountMinor)),
            ]),
          ),
        const Divider(height: 20),
        Row(children: [
          Expanded(child: Text(totalLabel, style: const TextStyle(fontWeight: FontWeight.w600))),
          Text(formatCad(total), key: const Key('price-total'),
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 18)),
        ]),
      ]);
}

/// A sentence saying something failed, with Try again.
class ErrorPanel extends StatelessWidget {
  const ErrorPanel(this.error, {super.key, this.onRetry});
  final Object error;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(error is ApiException ? (error as ApiException).message : 'Something went wrong. Try again.',
                textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
            ],
          ]),
        ),
      );
}

/// A note that something is a stand-in (sample data, an estimate, payment not connected).
class StandInNote extends StatelessWidget {
  const StandInNote(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: Palette.gold.withValues(alpha: .5))),
        child: Text(text, style: const TextStyle(fontSize: 12, color: Palette.muted)),
      );
}

/// Shown when the app was built without a Supabase project.
class NotConnectedApp extends StatelessWidget {
  const NotConnectedApp({super.key, required this.appName});
  final String appName;
  @override
  Widget build(BuildContext context) => MaterialApp(
        theme: conciergeTheme(),
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Spacer(),
                const Wordmark(),
                const SizedBox(height: 24),
                Text('$appName is not connected', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 12),
                const Text('This build was made without a CONCIERGE server. Build it again with '
                    '--dart-define=SUPABASE_URL=https://<project>.supabase.co and '
                    '--dart-define=SUPABASE_ANON_KEY=<anon key>.'),
                const Spacer(),
              ]),
            ),
          ),
        ),
      );
}

/// Sign in and create an account (email and password). Used by every app.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.api, required this.subtitle, this.allowSignUp = true});
  final ConciergeApi api;
  final String subtitle;
  final bool allowSignUp;
  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _email = TextEditingController(), _password = TextEditingController(), _name = TextEditingController();
  bool _creating = false, _busy = false;
  String? _error, _info;

  Future<void> _submit() async {
    if (_busy) return;
    final email = _email.text.trim(), pw = _password.text, name = _name.text.trim();
    String? problem;
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) problem = 'Enter your email address.';
    if (problem == null && pw.length < 8) problem = 'Choose a password of at least 8 characters.';
    if (problem == null && _creating && name.isEmpty) problem = 'Enter your name.';
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      if (_creating) {
        await widget.api.signUp(email, pw, name);
        if (widget.api.userId == null && mounted) {
          setState(() => _info = 'Check your email: open the link we sent to confirm your account, then sign in.');
        }
      } else {
        await widget.api.signIn(email, pw);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(28), children: [
            const SizedBox(height: 48),
            const Wordmark(size: 26),
            const SizedBox(height: 10),
            Text(widget.subtitle, style: const TextStyle(color: Palette.muted)),
            const SizedBox(height: 40),
            Text(_creating ? 'Create your account' : 'Sign in', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 20),
            if (_creating) ...[
              TextField(key: const Key('name'), controller: _name, decoration: const InputDecoration(labelText: 'Your name'),
                  textCapitalization: TextCapitalization.words),
              const SizedBox(height: 12),
            ],
            TextField(key: const Key('email'), controller: _email, keyboardType: TextInputType.emailAddress,
                autocorrect: false, decoration: const InputDecoration(labelText: 'Email')),
            const SizedBox(height: 12),
            TextField(key: const Key('password'), controller: _password, obscureText: true,
                decoration: const InputDecoration(labelText: 'Password'), onSubmitted: (_) => _submit()),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 14),
                child: Text(_error!, style: const TextStyle(color: Palette.danger))),
            if (_info != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(_info!)),
            const SizedBox(height: 22),
            FilledButton(key: const Key('submit'), onPressed: _busy ? null : _submit,
                child: Text(_busy ? 'One moment…' : (_creating ? 'Create account' : 'Sign in'))),
            if (widget.allowSignUp)
              TextButton(
                onPressed: _busy ? null : () => setState(() {
                  _creating = !_creating;
                  _error = null;
                }),
                child: Text(_creating ? 'I have an account' : 'New here? Create an account'),
              ),
          ]),
        ),
      );
}

/// Gives every screen below it the API.
class ApiScope extends InheritedWidget {
  const ApiScope({super.key, required this.api, required super.child});
  final ConciergeApi api;
  static ConciergeApi of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ApiScope>()!.api;
  @override
  bool updateShouldNotify(ApiScope old) => old.api != api;
}

/// Shows the signed-in part of an app, or the sign-in screen; follows signing in and out.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.api, required this.signedIn, required this.signIn});
  final ConciergeApi api;
  final WidgetBuilder signedIn;
  final WidgetBuilder signIn;
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late String? _user = widget.api.userId;
  late final _sub = widget.api.userChanges.listen((u) {
    if (mounted && u != _user) setState(() => _user = u);
  });
  @override
  void initState() {
    super.initState();
    _sub;
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _user == null ? widget.signIn(context) : KeyedSubtree(key: ValueKey(_user), child: widget.signedIn(context));
}
/// An invoice: number, total and state; opens to its lines. The desk passes its actions.
class InvoiceTile extends StatelessWidget {
  const InvoiceTile({super.key, required this.invoice, this.actions = const []});
  final Invoice invoice;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) {
    final i = invoice;
    return Card(
      key: Key('invoice-${i.id}'),
      child: ExpansionTile(
        title: Text('${i.number} · ${formatCad(i.total)}'),
        subtitle: Text(
          '${shortDate(i.periodStart)} – ${shortDate(i.periodEnd)} · ${i.statusLabel}'
          '${i.status == 'issued' ? ', by ${shortDate(i.dueOn)}' : ''}'
          '${i.paidReference == null ? '' : ' · ${i.paidReference}'}${i.voidReason == null ? '' : ' · ${i.voidReason}'}',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          for (final l in i.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(child: Text(l.label, style: const TextStyle(fontSize: 13))),
                  Text(formatCad(l.amount)),
                ],
              ),
            ),
          const Divider(),
          Row(
            children: [
              const Expanded(child: Text('Subtotal')),
              Text(formatCad(i.subtotal)),
            ],
          ),
          Row(
            children: [
              const Expanded(child: Text('HST')),
              Text(formatCad(i.tax)),
            ],
          ),
          Row(
            children: [
              const Expanded(
                child: Text('Total', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
              Text(formatCad(i.total), style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
          if (actions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(spacing: 8, children: actions),
            ),
        ],
      ),
    );
  }
}
