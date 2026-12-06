import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';

import 'drive_screen.dart';
import 'lost_screen.dart';

/// Opens what a notice is about: a lost property report opens Lost property, a ride its page.
Future<void> openPartnerNotice(BuildContext context, Notice n) => Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => n.lostId != null ? const LostItemsScreen() : DriveScreen(rideId: n.rideId!)));
