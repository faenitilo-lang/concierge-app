import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import '../app.dart';
import 'lost_property.dart';
import 'ride_screen.dart';

/// Opens what a notice is about: a lost property report opens Lost property, a ride its page.
Future<void> openCustomerNotice(BuildContext context, Notice n) => Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => n.lostId != null ? const LostPropertyScreen() : RideScreen(rideId: n.rideId!)));

/// The customer's bell, read again as often as the rest of the app.
class CustomerBell extends StatelessWidget {
  const CustomerBell({super.key});
  @override
  Widget build(BuildContext context) =>
      NoticesBell(open: openCustomerNotice, refreshEvery: RefreshScope.of(context));
}
