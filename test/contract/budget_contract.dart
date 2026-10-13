import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a [BudgetRepository] wired to a controllable backend double.
///
/// One driver per implementation (Http and Supabase). The contract only talks
/// to the repository interface, so every implementation is held to the same
/// observable behavior.
abstract class BudgetContractDriver {
  /// Human readable implementation name used in test titles.
  String get name;

  /// Non-null when this variant cannot run yet; the group is then reported as
  /// skipped with this reason instead of silently passing.
  String? get skipReason => null;

  /// A repository whose backend lists [budgets] (personal and household).
  Future<BudgetRepository> withBudgets(List<Budget> budgets);

  /// A repository whose backend accepts every write (create, update, delete,
  /// reorder).
  Future<BudgetRepository> accepting();

  /// A repository whose backend rejects a reorder because an `expected_order`
  /// is stale (someone else reordered first).
  Future<BudgetRepository> staleReorder();

  /// A repository whose backend rejects every call with a server error.
  Future<BudgetRepository> failing();
}

Budget budgetFixture(
  String id, {
  int order = 0,
  double limit = 200000,
  double current = 0,
  bool recurrent = true,
}) => Budget(
  id: id,
  userId: 'user-1',
  category: 'Cat $id',
  limitAmount: limit,
  period: 'monthly',
  currentAmount: current,
  isRecurrent: recurrent,
  displayOrder: order,
);

/// The wire shape both backends answer with (Go JSON / `fz_budget_to_json`).
Map<String, dynamic> budgetWireJson(Budget b) => {
  'id': b.id,
  'user_id': b.userId,
  'household_id': null,
  'category': b.category,
  'type': b.type,
  'target_amount': b.targetAmount,
  'current_amount': b.currentAmount,
  'target_date': null,
  'icon': b.icon,
  'color': b.color,
  'is_archived': false,
  'limit_amount': b.limitAmount,
  'period': b.period,
  'months': b.months,
  'is_recurrent': b.isRecurrent,
  'monthly_quota': b.monthlyQuota,
  'display_order': b.displayOrder,
  'created_at': '2026-03-10T15:31:00+00:00',
};

/// Behavior every [BudgetRepository] implementation must satisfy.
void runBudgetContract(BudgetContractDriver driver) {
  group('${driver.name} satisfies the BudgetRepository contract', () {
    test('getBudgets returns the stored budgets in order', () async {
      final repo = await driver.withBudgets([
        budgetFixture('b-1', current: 50000.5),
        budgetFixture('b-2', order: 1, limit: 90000, recurrent: false),
      ]);

      final list = await repo.getBudgets();

      expect(list.map((b) => b.id), ['b-1', 'b-2']);
      expect(list.first.limitAmount, 200000);
      expect(list.first.currentAmount, 50000.5);
      expect(list.first.isRecurrent, isTrue);
      expect(list.last.displayOrder, 1);
      expect(list.last.isRecurrent, isFalse);
    });

    test('getBudgets returns an empty list when there are none', () async {
      final repo = await driver.withBudgets(const []);

      expect(await repo.getBudgets(), isEmpty);
    });

    test('getBudgets scoped to a household returns its budgets', () async {
      final repo = await driver.withBudgets([budgetFixture('h-1')]);

      final list = await repo.getBudgets(householdId: 'house-1');

      expect(list.single.id, 'h-1');
    });

    test('create, update, delete and reorder complete', () async {
      final repo = await driver.accepting();

      await repo.createBudget(
        category: 'Didi',
        amount: 200000,
        period: 'monthly',
        isRecurrent: true,
      );
      await repo.updateBudget(budgetFixture('b-1', limit: 250000));
      await repo.deleteBudget('b-1');
      await repo.reorderBudgets([
        budgetFixture('b-2', order: 1),
        budgetFixture('b-1'),
      ]);
      await repo.reorderBudgets([
        budgetFixture('h-2', order: 1),
        budgetFixture('h-1'),
      ], householdId: 'house-1');
    });

    test('a stale reorder is a ConflictFailure', () async {
      final repo = await driver.staleReorder();

      await expectLater(
        repo.reorderBudgets([
          budgetFixture('b-2', order: 1),
          budgetFixture('b-1'),
        ]),
        throwsA(isA<ConflictFailure>()),
      );
    });

    test('a failing backend is never reported as a reorder conflict', () async {
      final repo = await driver.failing();

      await expectLater(
        repo.reorderBudgets([budgetFixture('b-1')]),
        throwsA(allOf(isA<DataFailure>(), isNot(isA<ConflictFailure>()))),
      );
    });

    test('every operation surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.getBudgets(), throwsException);
      expect(
        repo.createBudget(category: 'x', amount: 1, period: 'monthly'),
        throwsException,
      );
      expect(repo.updateBudget(budgetFixture('b-1')), throwsException);
      expect(repo.deleteBudget('b-1'), throwsException);
    });
  }, skip: driver.skipReason);
}
