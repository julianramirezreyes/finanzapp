import 'package:finanzapp_v2/features/history/domain/history_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the backend knows for a period, in domain terms. Each driver turns it
/// into its own transport stub: the Go response for Http, the
/// `fz_personal_history` / `fz_yearly_summary` JSON for Supabase (both use the
/// same key names and number shapes).
class HistoryScenario {
  const HistoryScenario({
    this.totalIncome = 0,
    this.totalExpense = 0,
    this.expensePersonal = 0,
    this.expenseHousehold = 0,
    this.movements = 0,
    this.householdIncome = 0,
    this.transactions = const [],
  });

  final double totalIncome;
  final double totalExpense;
  final double expensePersonal;
  final double expenseHousehold;
  final double movements;
  final double householdIncome;
  final List<Map<String, dynamic>> transactions;

  double get balance => totalIncome - totalExpense;
}

/// Builds a [HistoryRepository] wired to a controllable backend double.
abstract class HistoryContractDriver {
  String get name;

  String? get skipReason => null;

  /// Non-null when this implementation intentionally differs from Go for an
  /// out-of-range month / year (user decision 2026-10-13: accepted delta 2).
  String? get invalidPeriodSkip => null;

  /// A repository whose backend answers [scenario] for both calls.
  Future<HistoryRepository> withScenario(HistoryScenario scenario);

  /// A repository whose backend rejects the period as out of range.
  Future<HistoryRepository> rejectingPeriod();

  /// A repository whose backend rejects every call with a server error.
  Future<HistoryRepository> failing();
}

/// Behavior every [HistoryRepository] implementation must satisfy.
void runHistoryContract(HistoryContractDriver driver) {
  group('${driver.name} satisfies the HistoryRepository contract', () {
    test('maps every aggregate of the personal history', () async {
      final repo = await driver.withScenario(
        const HistoryScenario(
          totalIncome: 1000000,
          totalExpense: 250000.5,
          expensePersonal: 200000.5,
          expenseHousehold: 50000,
          movements: 1500001,
          transactions: [
            {'id': 't1', 'amount': 1000000},
            {'id': 't2', 'amount': 250000.5},
          ],
        ),
      );

      final s = await repo.getPersonalHistory(month: 6, year: 2026);

      expect(s.totalIncome, 1000000);
      expect(s.totalExpense, 250000.5);
      expect(s.expensePersonal, 200000.5);
      expect(s.expenseHousehold, 50000);
      expect(s.movements, 1500001);
      expect(s.balance, 749999.5);
      expect(s.count, 2);
      expect(s.transactions, hasLength(2));
    });

    test('an empty month is all zeros with no rows', () async {
      final repo = await driver.withScenario(const HistoryScenario());

      final s = await repo.getPersonalHistory(month: 1, year: 2026);

      expect(s.totalIncome, 0);
      expect(s.totalExpense, 0);
      expect(s.balance, 0);
      expect(s.count, 0);
      expect(s.transactions, isEmpty);
    });

    test('works without month and year (current period)', () async {
      final repo = await driver.withScenario(
        const HistoryScenario(totalIncome: 10),
      );

      expect((await repo.getPersonalHistory()).totalIncome, 10);
      expect((await repo.getYearlySummary()).totalIncome, 10);
    });

    test(
      'maps the yearly summary with the personal / household split',
      () async {
        final repo = await driver.withScenario(
          const HistoryScenario(
            totalIncome: 1200000,
            totalExpense: 300000,
            expensePersonal: 250000,
            expenseHousehold: 50000,
            householdIncome: 200000,
          ),
        );

        final s = await repo.getYearlySummary(year: 2026);

        expect(s.totalIncome, 1200000);
        expect(s.totalExpense, 300000);
        expect(s.balance, 900000);
        expect(s.personalIncome, 1000000);
        expect(s.personalExpense, 250000);
        expect(s.householdIncome, 200000);
        expect(s.householdExpense, 50000);
      },
    );

    test('an out-of-range period is rejected as a validation error', () async {
      final repo = await driver.rejectingPeriod();

      expect(repo.getPersonalHistory(month: 13, year: 2026), throwsException);
      expect(repo.getYearlySummary(year: 1800), throwsException);
    }, skip: driver.invalidPeriodSkip);

    test('every operation surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.getPersonalHistory(month: 6, year: 2026), throwsException);
      expect(repo.getYearlySummary(year: 2026), throwsException);
    });
  }, skip: driver.skipReason);
}
