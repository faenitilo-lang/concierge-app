import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'business_screens.dart';
import 'lost_property.dart';
import 'saved_places_screen.dart';
import 'wallet_screens.dart';

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key, this.now, this.pickTime, this.pickDate});

  /// The clock and pickers (tests pass them).
  final DateTime Function()? now;
  final TimePick? pickTime;
  final DatePick? pickDate;
  @override
  Widget build(BuildContext context) {
    final api = ApiScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        WalletSection(now: now, pickTime: pickTime, pickDate: pickDate),
        const SizedBox(height: 24),
        const BusinessSection(),
        const SizedBox(height: 24),
        const StandInNote('Saved cards and receipts arrive when payments are connected.'),
        const SizedBox(height: 24),
        ListTile(
          key: const Key('open-details'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.person_outline),
          title: const Text('Your details'),
          subtitle: const Text('Name, phone and sign-in email'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DetailsScreen())),
        ),
        ListTile(
          key: const Key('open-places'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.bookmark_outline),
          title: const Text('Saved places'),
          subtitle: const Text('Home, Work and others, offered first when you book'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SavedPlacesScreen())),
        ),
        ListTile(
          key: const Key('open-lost'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.search),
          title: const Text('Lost property'),
          subtitle: const Text('Something you left in a car'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LostPropertyScreen())),
        ),
        ListTile(
          key: const Key('open-help'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.help_outline),
          title: const Text('Privacy, terms and help'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HelpScreen())),
        ),
        const SizedBox(height: 12),
        OutlinedButton(key: const Key('sign-out'), onPressed: api.signOut, child: const Text('Sign out')),
        const SizedBox(height: 12),
        TextButton(
          key: const Key('open-close-account'),
          onPressed: () =>
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CloseAccountScreen())),
          child: const Text('Close my account', style: TextStyle(color: Palette.danger)),
        ),
      ]),
    );
  }
}
