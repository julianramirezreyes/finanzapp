import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (RPC) implementation of [BudgetConfigRepository].
///
/// Reads use `fz_get_budget_config` (SQL `NULL` when no config exists yet,
/// mapped to the empty config like the Go 404) and writes use
/// `fz_upsert_budget_config`, which validates the waterfall percentages.
class SupabaseBudgetConfigRepository implements BudgetConfigRepository {
  SupabaseBudgetConfigRepository(this._client);

  final SupabaseClient _client;

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);

  @override
  Future<BudgetConfig> getConfig(String type, {String? householdId}) =>
      _call(() async {
        final result = await _client.rpc<dynamic>(
          'fz_get_budget_config',
          params: {'p_type': type, 'p_household_id': ?householdId},
        );
        if (result == null) {
          return BudgetConfig(
            id: '', // Empty ID indicates new
            updatedAt: DateTime.now(),
            householdId: householdId,
          );
        }
        return BudgetConfig.fromJson(Map<String, dynamic>.from(result as Map));
      });

  @override
  Future<BudgetConfig> upsertConfig(BudgetConfig config) => _call(() async {
    final result = await _client.rpc<dynamic>(
      'fz_upsert_budget_config',
      params: {'p': config.toJson()},
    );
    return BudgetConfig.fromJson(Map<String, dynamic>.from(result as Map));
  });
}
