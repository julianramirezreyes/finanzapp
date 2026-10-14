import 'package:finanzapp_v2/features/history/data/http_history_repository.dart';
import 'package:finanzapp_v2/features/history/domain/history_repository.dart';

import '../../support/fake_dio_adapter.dart';
import '../history_contract.dart';

/// Drives [HttpHistoryRepository] through a [FakeDioAdapter] transport.
class HttpHistoryDriver implements HistoryContractDriver {
  @override
  String get name => 'HttpHistoryRepository';

  @override
  String? get skipReason => null;

  /// Go answered 200 with an empty result for any integer month / year; the
  /// Supabase RPCs reject them (FZ400), an accepted delta (2026-10-13).
  @override
  String? get invalidPeriodSkip =>
      'Accepted delta: Go answers 200 with an empty result for an '
      'out-of-range month / year; Supabase rejects it with FZ400.';

  HistoryRepository _repo(FakeDioAdapter adapter) =>
      HttpHistoryRepository(buildFakeDio(adapter));

  /// The Go response (the endpoint is chosen by the request path).
  @override
  Future<HistoryRepository> withScenario(HistoryScenario s) async {
    final adapter = FakeDioAdapter(
      statusCode: 200,
      responseJson: goHistoryJson(s),
    );
    return _repo(adapter);
  }

  @override
  Future<HistoryRepository> rejectingPeriod() async =>
      _repo(FakeDioAdapter(statusCode: 400, responseText: 'invalid period'));

  @override
  Future<HistoryRepository> failing() async =>
      _repo(FakeDioAdapter(statusCode: 500, responseText: 'server error'));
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
