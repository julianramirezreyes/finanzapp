import 'package:finanzapp_v2/features/periods/domain/period.dart';
import 'package:finanzapp_v2/features/periods/domain/settlement.dart';

/// Source-agnostic access to household periods and their settlement.
abstract interface class PeriodRepository {
  Future<List<Period>> getPeriods(String householdId);

  Future<void> createPeriod(String householdId, int year, int month);

  /// Settlement preview (dry-run, or the frozen result when already settled).
  Future<Settlement> getSettlement(String householdId, String periodId);

  /// Executes the settlement (locks the period).
  Future<void> executeSettlement(String householdId, String periodId);
}
