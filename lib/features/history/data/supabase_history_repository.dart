import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/history/domain/history_repository.dart';
import 'package:finanzapp_v2/features/history/domain/personal_history_summary.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (RPC) implementation of [HistoryRepository].
///
/// `fz_personal_history(p_month, p_year)` and `fz_yearly_summary(p_year)`
/// return JSON with the key names and number shapes the existing
/// `fromJson` factories read, so the payload is fed to them unchanged.
/// Omitted arguments are not sent: the server defaults them to the current
/// America/Bogota month / year. Identity is `auth.uid()` on the server; no
/// user id is ever sent.
///
/// Failures arrive as `DataFailure`s via `mapPostgrestError`: `FZ400` (month
/// outside 1..12 or year outside 1900..2200) is a `ValidationFailure` and
/// `FZ401` (no session) an `UnauthenticatedFailure`.
class SupabaseHistoryRepository implements HistoryRepository {
  SupabaseHistoryRepository(this._client);

  final SupabaseClient _client;

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);

  @override
  Future<PersonalHistorySummary> getPersonalHistory({int? month, int? year}) =>
      _call(() async {
        requireSessionUserId(_client);
        final result = await _client.rpc<dynamic>(
          'fz_personal_history',
          params: {'p_month': ?month, 'p_year': ?year},
        );
        return PersonalHistorySummary.fromJson(
          Map<String, dynamic>.from(result as Map),
        );
      });

  @override
  Future<YearlySummary> getYearlySummary({int? year}) => _call(() async {
    requireSessionUserId(_client);
    final result = await _client.rpc<dynamic>(
      'fz_yearly_summary',
      params: {'p_year': ?year},
    );
    return YearlySummary.fromJson(Map<String, dynamic>.from(result as Map));
  });
}
