/// Whether [url] points at the LOCAL Supabase stack (loopback host only).
///
/// The live suite creates throwaway users, so it must never run against a
/// hosted project.
bool isLocalSupabaseUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasScheme) return false;
  const loopback = {'127.0.0.1', 'localhost', '::1'};
  return loopback.contains(uri.host);
}

/// Connection settings for the live suite, read from the environment only.
///
/// Values come from `--dart-define` / `--dart-define-from-file=env/local.json`
/// (gitignored). Nothing is hardcoded and nothing is read from committed files.
class LiveConfig {
  const LiveConfig._({
    required this.url,
    required this.anonKey,
    this.skipReason,
  });

  /// Resolves the config from raw values. Pass the `String.fromEnvironment`
  /// results of `SUPABASE_URL` and `SUPABASE_ANON_KEY`.
  factory LiveConfig.resolve({required String url, required String anonKey}) {
    if (url.isEmpty || anonKey.isEmpty) {
      return LiveConfig._(
        url: url,
        anonKey: anonKey,
        skipReason:
            'SUPABASE_URL / SUPABASE_ANON_KEY are not set. Run with '
            '--dart-define-from-file=env/local.json (local stack keys).',
      );
    }
    if (!isLocalSupabaseUrl(url)) {
      return LiveConfig._(
        url: url,
        anonKey: anonKey,
        skipReason:
            'SUPABASE_URL is not a local stack URL; the live suite creates '
            'throwaway users and only runs against localhost.',
      );
    }
    return LiveConfig._(url: url, anonKey: anonKey);
  }

  final String url;
  final String anonKey;

  /// Non-null when the live suite must be skipped, with the reason.
  final String? skipReason;

  bool get isUsable => skipReason == null;
}
