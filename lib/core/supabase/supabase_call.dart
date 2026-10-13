import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/postgrest_failure_mapper.dart';
import 'package:finanzapp_v2/core/data/session_retry.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The signed-in user id from the current session.
///
/// Used only as an explicit read filter; authorization is always decided by
/// RLS and `auth.uid()` on the server (spec SDA-6).
String requireSessionUserId(SupabaseClient client) {
  final id = client.auth.currentUser?.id;
  if (id == null) {
    throw const UnauthenticatedFailure(
      'Tu sesión expiró. Inicia sesión de nuevo',
    );
  }
  return id;
}

/// Runs [action] with one session refresh on auth failure and maps any native
/// error to a [DataFailure].
Future<T> supabaseCall<T>(SupabaseClient client, Future<T> Function() action) {
  return withSessionRetry(
    () async {
      try {
        return await action();
      } on DataFailure {
        rethrow;
      } catch (e) {
        throw mapPostgrestError(e);
      }
    },
    refresh: () async {
      await client.auth.refreshSession();
    },
    signOut: client.auth.signOut,
  );
}
