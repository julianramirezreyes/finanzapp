import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/budgets/domain/personal_income.dart';
import 'package:finanzapp_v2/features/budgets/domain/personal_income_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase implementation of [PersonalIncomeRepository].
///
/// `authenticated` cannot write `finanzapp_personal_incomes`. Listing and
/// replacing go through `fz_list_personal_incomes` and
/// `fz_replace_personal_incomes`. The caller is `auth.uid()` on the server.
class SupabasePersonalIncomeRepository implements PersonalIncomeRepository {
  SupabasePersonalIncomeRepository(this._client);

  final SupabaseClient _client;

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);

  List<PersonalIncome> _parse(dynamic result) {
    if (result == null) return const <PersonalIncome>[];
    return [
      for (final row in result as List)
        PersonalIncome.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  @override
  Future<List<PersonalIncome>> list() => _call(() async {
    final result = await _client.rpc<dynamic>('fz_list_personal_incomes');
    return _parse(result);
  });

  @override
  Future<List<PersonalIncome>> replace(List<PersonalIncome> incomes) =>
      _call(() async {
        final result = await _client.rpc<dynamic>(
          'fz_replace_personal_incomes',
          params: {
            'p': [
              for (final income in incomes)
                {'name': income.name, 'amount': income.amount},
            ],
          },
        );
        return _parse(result);
      });
}
