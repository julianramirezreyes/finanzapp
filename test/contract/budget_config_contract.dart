import 'package:finanzapp_v2/features/budgets/domain/budget_config.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a [BudgetConfigRepository] wired to a controllable backend double.
abstract class BudgetConfigContractDriver {
  /// Human readable implementation name used in test titles.
  String get name;

  /// Non-null when this variant cannot run yet; the group is then reported as
  /// skipped with this reason instead of silently passing.
  String? get skipReason => null;

  /// A repository whose backend holds [config].
  Future<BudgetConfigRepository> withConfig(BudgetConfig config);

  /// A repository whose backend has no config yet.
  Future<BudgetConfigRepository> withoutConfig();

  /// A repository whose backend rejects a save because the waterfall
  /// percentages do not sum to 100.
  Future<BudgetConfigRepository> rejectingPercentages();

  /// A repository whose backend rejects every call with a server error.
  Future<BudgetConfigRepository> failing();
}

BudgetConfig budgetConfigFixture({String? householdId}) => BudgetConfig(
  id: 'cfg-1',
  householdId: householdId,
  userId: householdId == null ? 'user-1' : null,
  incomeA: 4000000,
  incomeB: 1000000.5,
  pctExpense: 50,
  pctSavings: 30,
  pctInvestment: 20,
  splitMethod: 'proportional',
  updatedAt: DateTime.utc(2026, 3, 10, 15, 31),
);

/// The wire shape both backends answer with (Go JSON / `fz_budget_config_to_json`).
Map<String, dynamic> configWireJson(BudgetConfig c) => {
  'id': c.id,
  'household_id': c.householdId,
  'user_id': c.userId,
  'income_a': c.incomeA,
  'income_b': c.incomeB,
  'personal_income': c.personalIncome,
  'pct_expense': c.pctExpense,
  'pct_savings': c.pctSavings,
  'pct_investment': c.pctInvestment,
  'pct_personal': c.pctPersonal,
  'split_method': c.splitMethod,
  'custom_split_a': c.customSplitA,
  'custom_split_b': c.customSplitB,
  'updated_at': c.updatedAt.toUtc().toIso8601String(),
};

/// Behavior every [BudgetConfigRepository] implementation must satisfy.
void runBudgetConfigContract(BudgetConfigContractDriver driver) {
  group('${driver.name} satisfies the BudgetConfigRepository contract', () {
    test('getConfig returns the stored configuration', () async {
      final repo = await driver.withConfig(budgetConfigFixture());

      final config = await repo.getConfig('personal');

      expect(config.id, 'cfg-1');
      expect(config.incomeA, 4000000);
      expect(config.incomeB, 1000000.5);
      expect(config.pctExpense, 50);
      expect(config.pctSavings, 30);
      expect(config.pctInvestment, 20);
      expect(config.splitMethod, 'proportional');
    });

    test('getConfig for a household returns the household config', () async {
      final repo = await driver.withConfig(
        budgetConfigFixture(householdId: 'house-1'),
      );

      final config = await repo.getConfig('household', householdId: 'house-1');

      expect(config.householdId, 'house-1');
    });

    test('no config yet is an empty config, never a failure', () async {
      final repo = await driver.withoutConfig();

      final config = await repo.getConfig('personal', householdId: 'hh-1');

      expect(config.id, '');
      expect(config.householdId, 'hh-1');
      expect(config.pctExpense, 50);
      expect(config.pctSavings, 30);
      expect(config.pctInvestment, 20);
    });

    test('upsertConfig returns the saved configuration', () async {
      final repo = await driver.withConfig(budgetConfigFixture());

      final saved = await repo.upsertConfig(
        BudgetConfig(id: '', incomeA: 4000000, updatedAt: DateTime.utc(2026)),
      );

      expect(saved.id, 'cfg-1');
      expect(saved.incomeA, 4000000);
    });

    test('percentages that do not sum to 100 are rejected', () async {
      final repo = await driver.rejectingPercentages();

      expect(
        repo.upsertConfig(
          BudgetConfig(id: '', pctExpense: 60, updatedAt: DateTime.utc(2026)),
        ),
        throwsException,
      );
    });

    test('every operation surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.getConfig('personal'), throwsException);
      expect(
        repo.upsertConfig(BudgetConfig(id: '', updatedAt: DateTime.utc(2026))),
        throwsException,
      );
    });
  }, skip: driver.skipReason);
}
