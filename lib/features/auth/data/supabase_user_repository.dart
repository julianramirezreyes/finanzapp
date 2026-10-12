import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/postgrest_failure_mapper.dart';
import 'package:finanzapp_v2/core/data/session_retry.dart';
import 'package:finanzapp_v2/features/auth/domain/user_profile.dart';
import 'package:finanzapp_v2/features/auth/domain/user_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (PostgREST + RPC) implementation of [UserRepository].
///
/// Identity comes from the session only: the user id is used as a filter, never
/// as an authorization input (RLS and `auth.uid()` decide, spec SDA-6).
class SupabaseUserRepository implements UserRepository {
  SupabaseUserRepository(this._client);

  final SupabaseClient _client;

  static const _table = 'finanzapp_users';
  static const _columns = 'id,email,full_name,created_at';

  @override
  Future<UserProfile> getMe() => _call(() async {
    final rows = await _client
        .from(_table)
        .select(_columns)
        .eq('id', _requireUserId());
    if (rows.isEmpty) {
      throw const NotFoundFailure('No se encontró tu perfil');
    }
    return UserProfile.fromJson(rows.first);
  });

  @override
  Future<void> updateProfile({required String fullName}) => _call(() async {
    final rows = await _client
        .from(_table)
        .update({'full_name': fullName})
        .eq('id', _requireUserId())
        .select('id');
    // RLS hides rows that are not ours: an empty result means nothing changed.
    if (rows.isEmpty) {
      throw const NotFoundFailure('No se encontró tu perfil');
    }
  });

  @override
  Future<void> ensureProvisioned() =>
      _call(() => _client.rpc('fz_ensure_current_user'));

  String _requireUserId() {
    final id = _client.auth.currentUser?.id;
    if (id == null) {
      throw const UnauthenticatedFailure(
        'Tu sesión expiró. Inicia sesión de nuevo',
      );
    }
    return id;
  }

  /// Runs [action] with one session refresh on auth failure and maps any
  /// native error to a [DataFailure].
  Future<T> _call<T>(Future<T> Function() action) {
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
        await _client.auth.refreshSession();
      },
      signOut: _client.auth.signOut,
    );
  }
}
