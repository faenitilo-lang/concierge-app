/// Which Supabase project the app talks to, given at build time:
/// `--dart-define=SUPABASE_URL=https://<ref>.supabase.co --dart-define=SUPABASE_ANON_KEY=<anon key>`.
/// Only the anon key ever goes in an app. With none given, the app says it is not connected.
class ConciergeConfig {
  const ConciergeConfig(this.url, this.anonKey);
  final String url, anonKey;

  static const fromEnvironment = ConciergeConfig(
    String.fromEnvironment('SUPABASE_URL'),
    String.fromEnvironment('SUPABASE_ANON_KEY'),
  );

  bool get isSet => Uri.tryParse(url)?.scheme == 'https' && anonKey.isNotEmpty;
}
