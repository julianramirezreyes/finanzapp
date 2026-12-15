import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/dashboard/domain/quick_access_repository.dart';
import 'package:finanzapp_v2/features/dashboard/domain/quick_access_selection.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase implementation of [QuickAccessRepository].
///
/// `authenticated` cannot write `finanzapp_user_preferences`. Reading and
/// saving go through `fz_get_quick_access` and `fz_set_quick_access`
/// (migration 060). The caller is `auth.uid()` on the server.
class SupabaseQuickAccessRepository implements QuickAccessRepository {
  SupabaseQuickAccessRepository(this._client);

  final SupabaseClient _client;

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);

  @override
  Future<QuickAccessSelection?> fetch() => _call(() async {
    final result = await _client.rpc<dynamic>('fz_get_quick_access');
    return QuickAccessSelection.fromJson(result);
  });

  @override
  Future<void> save(QuickAccessSelection selection) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_set_quick_access',
      params: {'p': selection.toJson()},
    );
  });
}
