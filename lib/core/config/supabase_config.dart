import 'package:supabase_flutter/supabase_flutter.dart';

/// Defaults used by a plain `flutter run` / `flutter build apk`. The anon key is
/// a public client key (protected by RLS); never put a service-role key,
/// database password or LAN address here (guarded by
/// `test/architecture/no_secrets_test.dart`).
const String kDefaultSupabaseUrl = 'https://hmtnewymuanlvdbfdmrh.supabase.co';
const String kDefaultSupabaseAnonKey =
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImhtdG5ld3ltdWFubHZkYmZkbXJoIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NjQxODE3ODcsImV4cCI6MjA3OTc1Nzc4N30.midJmbMWczpGBRnrXHzjNS1xkeu7wowT9JTWKeocGyU';

/// Override with `--dart-define=SUPABASE_URL=...` (for example the local stack).
const String kSupabaseUrl = String.fromEnvironment(
  'SUPABASE_URL',
  defaultValue: kDefaultSupabaseUrl,
);

/// Override with `--dart-define=SUPABASE_ANON_KEY=...`.
const String kSupabaseAnonKey = String.fromEnvironment(
  'SUPABASE_ANON_KEY',
  defaultValue: kDefaultSupabaseAnonKey,
);

Future<void> initSupabase() async {
  await Supabase.initialize(url: kSupabaseUrl, anonKey: kSupabaseAnonKey);
}
