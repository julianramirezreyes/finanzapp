import 'package:finanzapp_v2/features/periods/domain/period.dart';
import 'package:finanzapp_v2/features/periods/domain/period_repository.dart';
import 'package:finanzapp_v2/features/periods/domain/settlement.dart';

/// In-memory [PeriodRepository] for UI tests: transport independent.
class FakePeriodRepository implements PeriodRepository {
  FakePeriodRepository({List<Period> periods = const [], this.settlement})
    : periods = List<Period>.of(periods);

  final List<Period> periods;
  final Settlement? settlement;
  final List<({String householdId, int year, int month})> created = [];
  final List<({String householdId, String periodId})> settled = [];

  @override
  Future<List<Period>> getPeriods(String householdId) async =>
      List<Period>.of(periods);

  @override
  Future<void> createPeriod(String householdId, int year, int month) async {
    created.add((householdId: householdId, year: year, month: month));
  }

  @override
  Future<Settlement> getSettlement(String householdId, String periodId) async =>
      settlement ??
      Settlement(
        totalAmount: 0,
        shareA: 0,
        shareB: 0,
        paidByA: 0,
        paidByB: 0,
        diffA: 0,
        diffB: 0,
        debtorId: '',
        creditorId: '',
        balance: 0,
      );

  @override
  Future<void> executeSettlement(String householdId, String periodId) async {
    settled.add((householdId: householdId, periodId: periodId));
  }
}
