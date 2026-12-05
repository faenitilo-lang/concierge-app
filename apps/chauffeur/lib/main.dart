import 'package:concierge_client/concierge_client.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const config = ConciergeConfig.fromEnvironment;
  if (!config.isSet) return runApp(const NotConnectedApp(appName: 'CONCIERGE Chauffeur'));
  await Supabase.initialize(url: config.url, anonKey: config.anonKey);
  runApp(ChauffeurApp(api: SupabaseConciergeApi(Supabase.instance.client)));
}
