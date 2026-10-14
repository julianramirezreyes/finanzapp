import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/household/domain/household.dart';
import 'package:finanzapp_v2/features/household/domain/household_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (RPC) implementation of [HouseholdRepository].
///
/// Every operation is a `fz_*` RPC (the household table has no client writes).
/// Identity is `auth.uid()` on the server: no user id is ever sent. The only
/// people a call names are the invitee (by email) and, for removal, the
/// TARGET member.
///
/// `fz_get_my_household()` answers the JSON `Household.fromJson` reads, or
/// SQL `null` when the user has no household: that is returned as `null`
/// (the Go 404), never as a failure.
///
/// Failures arrive as `DataFailure`s via `mapPostgrestError`: `FZ400`
/// (blank email, yourself, admin leaving) is a `ValidationFailure`, `FZ403`
/// (not a party, not the invitee, not the admin) a `ForbiddenFailure`, `FZ404`
/// (unknown email) a `NotFoundFailure` and `FZ409` (not pending, household
/// full or closed, duplicate request, already in an active household) a
/// `ConflictFailure`.
class SupabaseHouseholdRepository implements HouseholdRepository {
  SupabaseHouseholdRepository(this._client);

  final SupabaseClient _client;

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, () async {
        requireSessionUserId(_client);
        return action();
      });

  @override
  Future<Household?> getMyHousehold() => _call(() async {
    final result = await _client.rpc<dynamic>('fz_get_my_household');
    if (result == null) return null;
    return Household.fromJson(Map<String, dynamic>.from(result as Map));
  });

  @override
  Future<void> requestHousehold(String email) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_request_household',
      params: {'p_email': email},
    );
  });

  @override
  Future<void> acceptHousehold(String householdId) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_accept_household',
      params: {'p_household_id': householdId},
    );
  });

  @override
  Future<void> removeMember(String householdId, String memberId) =>
      _call(() async {
        await _client.rpc<dynamic>(
          'fz_remove_household_member',
          params: {'p_household_id': householdId, 'p_member_id': memberId},
        );
      });

  @override
  Future<void> inviteMember(String householdId, String email) =>
      _call(() async {
        await _client.rpc<dynamic>(
          'fz_invite_household_member',
          params: {'p_household_id': householdId, 'p_email': email},
        );
      });
}
