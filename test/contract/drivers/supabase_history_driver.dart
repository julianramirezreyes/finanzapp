import 'package:finanzapp_v2/features/history/data/supabase_history_repository.dart';
import 'package:finanzapp_v2/features/history/domain/history_repository.dart';

import '../../support/fake_supabase_http.dart';
import '../history_contract.dart';

/// Drives [SupabaseHistoryRepository] through a [FakeSupabaseHttp] transport.
class SupabaseHistoryDriver implements HistoryContractDriver {
  @override
  String get name => 'SupabaseHistoryRepository';

  @override
  String? get skipReason => null;

  @override
  String? get invalidPeriodSkip => null;

  Future<HistoryRepository> _repo(List<FakeResponse> replies) async {
    final fake = FakeSupabaseHttp();
    replies.forEach(fake.enqueue);
    await fake.signInAs('u-session');
    return SupabaseHistoryRepository(fake.client);
  }

  /// The RPC JSON for [s]: same key names and number shapes as the former Go DTOs.
  @override
  Future<HistoryRepository> withScenario(HistoryScenario s) =>
      _repo([for (var i = 0; i < 4; i++) FakeResponse.json(goHistoryJson(s))]);

  @override
  Future<HistoryRepository> rejectingPeriod() => _repo([
    for (var i = 0; i < 2; i++)
      FakeResponse.error(400, code: 'FZ400', message: 'Periodo inválido'),
  ]);

  @override
  Future<HistoryRepository> failing() => _repo([
    for (var i = 0; i < 2; i++)
      FakeResponse.error(500, code: 'XX000', message: 'internal error'),
  ]);
}

/// One body valid for both Go endpoints: the personal-history keys plus the
/// yearly keys (each DTO reads only its own).
Map<String, dynamic> goHistoryJson(HistoryScenario s) => {
  'total_income': s.totalIncome,
  'total_expense': s.totalExpense,
  'expense_personal': s.expensePersonal,
  'expense_household': s.expenseHousehold,
  'movements': s.movements,
  'balance': s.balance,
  'count': s.transactions.length,
  'transactions': s.transactions,
  'personal_income': s.totalIncome - s.householdIncome,
  'personal_expense': s.expensePersonal,
  'household_income': s.householdIncome,
  'household_expense': s.expenseHousehold,
};
