import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'business_screens.dart';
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
        OutlinedButton(key: const Key('sign-out'), onPressed: api.signOut, child: const Text('Sign out')),
      ]),
    );
  }
}
