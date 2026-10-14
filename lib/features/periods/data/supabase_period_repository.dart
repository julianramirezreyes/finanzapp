import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/periods/domain/period.dart';
import 'package:finanzapp_v2/features/periods/domain/period_repository.dart';
import 'package:finanzapp_v2/features/periods/domain/settlement.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (RPC) implementation of [PeriodRepository].
///
/// * `fz_list_periods(p_household_id)` answers a JSON array (newest first)
///   that `Period.fromJson` reads as is.
/// * `fz_create_period(p_household_id, p_year, p_month)` is idempotent (an
///   existing month is returned untouched); its body is ignored.
/// * `fz_get_settlement(p_period_id)` and `fz_toggle_settlement(p_period_id)`
///   take ONLY the period id: the household is derived from the period on the
///   server, so the `householdId` of [getSettlement] and [executeSettlement]
///   is accepted for signature parity and not sent. Numbers are JSON numerics
///   and are read as `num` by `Settlement.fromJson`.
///
/// [executeSettlement] is a TOGGLE, exactly like the Go endpoint: the first
/// call settles the period and the next one reopens it. Callers must refresh
/// the period list and the preview after each call.
///
/// Failures arrive as `DataFailure`s via `mapPostgrestError`: `FZ400`
/// (year / month out of range) is a `ValidationFailure`, `FZ403` (not an
/// active member, nonexistent id) a `ForbiddenFailure` and `FZ423` (locked
/// period) a `PeriodClosedFailure`.
class SupabasePeriodRepository implements PeriodRepository {
  SupabasePeriodRepository(this._client);

  final SupabaseClient _client;

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, () async {
        requireSessionUserId(_client);
        return action();
      });

  @override
  Future<List<Period>> getPeriods(String householdId) => _call(() async {
    final result = await _client.rpc<dynamic>(
      'fz_list_periods',
      params: {'p_household_id': householdId},
    );
    return (result as List)
        .map((json) => Period.fromJson(Map<String, dynamic>.from(json as Map)))
        .toList();
  });

  @override
  Future<void> createPeriod(String householdId, int year, int month) =>
      _call(() async {
        await _client.rpc<dynamic>(
          'fz_create_period',
          params: {
            'p_household_id': householdId,
            'p_year': year,
            'p_month': month,
          },
        );
      });

  @override
  Future<Settlement> getSettlement(String householdId, String periodId) =>
      _call(() async {
        final result = await _client.rpc<dynamic>(
          'fz_get_settlement',
          params: {'p_period_id': periodId},
        );
        return Settlement.fromJson(Map<String, dynamic>.from(result as Map));
      });

  @override
  Future<void> executeSettlement(String householdId, String periodId) =>
      _call(() async {
        await _client.rpc<dynamic>(
          'fz_toggle_settlement',
          params: {'p_period_id': periodId},
        );
      });
}
