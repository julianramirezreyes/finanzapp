import 'package:finanzapp_v2/features/history/domain/history_repository.dart';
import 'package:finanzapp_v2/features/history/domain/personal_history_summary.dart';

/// In-memory [HistoryRepository] for UI tests: transport independent.
class FakeHistoryRepository implements HistoryRepository {
  FakeHistoryRepository({this.personal, this.yearly});

  final PersonalHistorySummary? personal;
  final YearlySummary? yearly;

  @override
  Future<PersonalHistorySummary> getPersonalHistory({
    int? month,
    int? year,
  }) async =>
      personal ??
      PersonalHistorySummary(
        totalIncome: 0,
        totalExpense: 0,
        expensePersonal: 0,
        expenseHousehold: 0,
        movements: 0,
        balance: 0,
        count: 0,
        transactions: const [],
      );

  @override
  Future<YearlySummary> getYearlySummary({int? year}) async =>
      yearly ??
      YearlySummary(
        totalIncome: 0,
        totalExpense: 0,
        balance: 0,
        personalIncome: 0,
        personalExpense: 0,
        householdIncome: 0,
        householdExpense: 0,
      );
}
