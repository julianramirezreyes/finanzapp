import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_aggregates.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_evaluation.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_repository.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_status.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (RPC) implementation of [TaxRepository].
///
/// The status is assembled client-side: `fz_tax_aggregates(p_year)` returns one
/// consistent snapshot (yearly figures, thresholds with the Go fallback, and
/// the caller's custom UVT) and [evaluateTaxStatus] does the pure threshold
/// arithmetic. The client has no direct access to the settings table; the UVT
/// is written by `fz_set_user_uvt`. Neither RPC takes a user id: identity is
/// `auth.uid()` on the server.
///
/// Failures arrive as `DataFailure`s via `mapPostgrestError`: `FZ400` (year
/// outside 1900..2200 or invalid UVT) is a `ValidationFailure` and `FZ404`
/// (profile not provisioned yet) a `NotFoundFailure`.
class SupabaseTaxRepository implements TaxRepository {
  SupabaseTaxRepository(this._client);

  final SupabaseClient _client;

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);

  @override
  Future<TaxStatus> getTaxStatus(int year) => _call(() async {
    requireSessionUserId(_client);
    final result = await _client.rpc<dynamic>(
      'fz_tax_aggregates',
      params: {'p_year': year},
    );
    return evaluateTaxStatus(
      TaxAggregates.fromJson(Map<String, dynamic>.from(result as Map)),
    );
  });

  @override
  Future<void> updateUvtValue(int year, double newValue) async {
    // NaN and infinity cannot be serialized to JSON; the server rejects every
    // other invalid value (FZ400).
    if (!newValue.isFinite) {
      throw const ValidationFailure('El valor de la UVT debe ser positivo');
    }
    await _call(() async {
      requireSessionUserId(_client);
      await _client.rpc<dynamic>(
        'fz_set_user_uvt',
        params: {'p_year': year, 'p_uvt_value': newValue},
      );
    });
  }
}
