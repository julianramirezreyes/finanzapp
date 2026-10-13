import 'dart:convert';
import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'local_guard.dart';

/// A throwaway user on the local stack together with its own authenticated
/// client. Credentials are generated per run, held in memory only and never
/// printed or persisted.
class LiveUser {
  LiveUser({
    required this.client,
    required this.id,
    required this.email,
    required this.fullName,
  });

  final SupabaseClient client;
  final String id;
  final String email;
  final String fullName;
}

/// Shared setup for the live suite: reads the local stack settings from the
/// build environment and signs up throwaway users.
///
/// Run with `flutter test test_live --dart-define-from-file=env/local.json`
/// (local stack URL and anon key; `env/local.json` is gitignored). The default
/// `flutter test` never runs this directory.
class LiveHarness {
  const LiveHarness._();

  static final LiveConfig config = LiveConfig.resolve(
    url: const String.fromEnvironment('SUPABASE_URL'),
    anonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
  );

  /// Reason to pass to `skip:` on every live group; null when runnable.
  static String? get skipReason => config.skipReason;

  /// A client with the anon key and no session.
  static SupabaseClient anonClient() => SupabaseClient(
    config.url,
    config.anonKey,
    authOptions: const AuthClientOptions(
      autoRefreshToken: false,
      authFlowType: AuthFlowType.implicit,
    ),
  );

  /// Signs up a throwaway user (local stack has email confirmation disabled)
  /// and returns it with a signed-in client.
  ///
  /// There is no signup trigger: the profile row only exists after
  /// `fz_ensure_current_user()`, which the app calls on sign-in. With
  /// [provision] true (default) the harness does the same; pass false to
  /// observe the raw post-signup state.
  static Future<LiveUser> signUp({
    String? fullName,
    bool provision = true,
  }) async {
    final suffix = _randomHex(6); // lowercase: auth normalizes emails
    final email = 'fz-live-$suffix@example.com';
    final name = fullName ?? 'Live $suffix';
    final client = anonClient();
    final response = await client.auth.signUp(
      email: email,
      password: _randomToken(24),
      data: {'full_name': name},
    );
    final user = response.user;
    if (user == null || response.session == null) {
      throw StateError(
        'Sign-up returned no session: is email confirmation disabled on the '
        'local stack (supabase/config.toml)?',
      );
    }
    if (provision) {
      await client.rpc<void>('fz_ensure_current_user');
    }
    return LiveUser(client: client, id: user.id, email: email, fullName: name);
  }

  /// Two independent signed-in users (A and B) for isolation checks.
  static Future<(LiveUser, LiveUser)> twoUsers() async {
    final a = await signUp();
    final b = await signUp();
    return (a, b);
  }

  static String _randomHex(int bytes) {
    final random = Random.secure();
    return List.generate(
      bytes,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static String _randomToken(int bytes) {
    final random = Random.secure();
    final data = List<int>.generate(bytes, (_) => random.nextInt(256));
    return base64Url.encode(data).replaceAll('=', '');
  }
}
