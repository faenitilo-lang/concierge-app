import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'business_screens.dart';

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final api = ApiScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const BusinessSection(),
        const SizedBox(height: 24),
        const StandInNote('Saved cards, receipts and rewards arrive with payments (phase 1+).'),
        const SizedBox(height: 24),
        OutlinedButton(key: const Key('sign-out'), onPressed: api.signOut, child: const Text('Sign out')),
      ]),
    );
  }
}
