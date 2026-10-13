import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/auth/data/user_repository.dart';

// Re-exported so existing importers of this file keep resolving the provider.
export 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart'
    show supabaseClientProvider;

final authStateProvider = StreamProvider<AuthState>((ref) {
  return ref.watch(supabaseClientProvider).auth.onAuthStateChange;
});

final userProvider = Provider<User?>((ref) {
  final authState = ref.watch(authStateProvider);
  return authState.asData?.value.session?.user;
});

/// Makes sure the signed-in user has a `finanzapp_users` row (idempotent JIT
/// provisioning; there is no signup trigger. Go middleware parity, RPC-12).
///
/// Runs once per sign-in, and once when a persisted session is restored at
/// startup. Only active when the user repository is switched to Supabase; with
/// the http flag the Go API provisions users itself and nothing happens here.
/// A failure never blocks the session: the next sign-in tries again.
///
/// Bootstrap-only like `sessionInvalidatorProvider`: read it once at the root
/// (see main.dart) so the listener lives for the whole session.
final userProvisioningProvider = Provider<void>((ref) {
  ref.listen<AsyncValue<AuthState>>(authStateProvider, (previous, next) {
    final state = next.asData?.value;
    if (state == null || state.session == null) return;
    final isSignIn =
        state.event == AuthChangeEvent.signedIn ||
        state.event == AuthChangeEvent.initialSession;
    if (!isSignIn) return;
    if (ref.read(dataSourceFlagsProvider).of(RepoKey.user) !=
        DataSource.supabase) {
      return;
    }
    unawaited(_ensureProvisioned(ref));
  });
}, name: 'userProvisioningProvider');

Future<void> _ensureProvisioned(Ref ref) async {
  try {
    await ref.read(userRepositoryProvider).ensureProvisioned();
  } catch (e) {
    debugPrint('User provisioning failed: $e');
  }
}

class AuthController extends StateNotifier<AsyncValue<void>> {
  final SupabaseClient _client;

  AuthController(this._client) : super(const AsyncValue.data(null));

  Future<void> signIn(String email, String password) async {
    state = const AsyncValue.loading();
    try {
      await _client.auth.signInWithPassword(email: email, password: password);
      state = const AsyncValue.data(null);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> signUp({
    required String email,
    required String password,
    required String fullName,
  }) async {
    state = const AsyncValue.loading();
    try {
      await _client.auth.signUp(
        email: email,
        password: password,
        data: {'full_name': fullName},
      );
      state = const AsyncValue.data(null);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }

  Future<void> signOut() async {
    state = const AsyncValue.loading();
    try {
      await _client.auth.signOut();
      state = const AsyncValue.data(null);
    } catch (e, st) {
      state = AsyncValue.error(e, st);
    }
  }
}

final authControllerProvider =
    StateNotifierProvider<AuthController, AsyncValue<void>>((ref) {
      return AuthController(ref.watch(supabaseClientProvider));
    });
