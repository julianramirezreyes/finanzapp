import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/supabase_budget_repository.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config.dart';
import 'package:finanzapp_v2/features/budgets/presentation/reorder_budgets_action.dart';
import 'package:finanzapp_v2/features/transactions/data/supabase_transaction_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/live_admin.dart';
import 'support/live_harness.dart';

/// Live checks of the budgets and budget-config slice against the LOCAL stack.
///
/// Needs `supabase start` + migrations applied through 038 (`supabase db
/// reset`) and `--dart-define-from-file=env/local.json`. Household tests also
/// need `SUPABASE_DB_CONTAINER` (membership fixtures are setup-only SQL).
/// Never part of default `flutter test`.
void main() {
  Future<void> newBudget(
    SupabaseBudgetRepository repo,
    String category, {
    double amount = 100000,
    String? householdId,
    bool recurrent = true,
  }) => repo.createBudget(
    category: category,
    amount: amount,
    period: 'monthly',
    isRecurrent: recurrent,
    householdId: householdId,
  );

  Future<Budget> byCategory(
    SupabaseBudgetRepository repo,
    String category, {
    String? householdId,
  }) async => (await repo.getBudgets(
    householdId: householdId,
  )).singleWhere((b) => b.category == category);

  BudgetConfig config({
    String? householdId,
    int expense = 50,
    int savings = 30,
    int investment = 20,
    double incomeA = 4000000,
    double splitA = 0.5,
  }) => BudgetConfig(
    id: '',
    householdId: householdId,
    incomeA: incomeA,
    pctExpense: expense,
    pctSavings: savings,
    pctInvestment: investment,
    customSplitA: splitA,
    updatedAt: DateTime.now(),
  );

  group('Supabase budgets against the local stack', () {
    test('create, list, update and delete a personal budget', () async {
      final a = await LiveHarness.signUp();
      final repo = SupabaseBudgetRepository(a.client);
      expect(await repo.getBudgets(), isEmpty);

      await newBudget(repo, 'Didi', amount: 200000.5);
      await newBudget(repo, 'Viaje', amount: 600000, recurrent: false);

      final list = await repo.getBudgets();
      expect(list.map((b) => b.category), ['Didi', 'Viaje']);
      expect(list.map((b) => b.displayOrder), [0, 1]);
      expect(list.first.limitAmount, 200000.5);
      expect(list.first.userId, a.id);
      expect(list.first.currentAmount, 0);
      expect(list.last.isRecurrent, isFalse);

      final didi = list.first;
      await repo.updateBudget(
        Budget(
          id: didi.id,
          userId: didi.userId,
          category: 'Didi Plus',
          limitAmount: 250000,
          period: 'monthly',
          isRecurrent: true,
        ),
      );
      final updated = await byCategory(repo, 'Didi Plus');
      expect(updated.id, didi.id);
      expect(updated.limitAmount, 250000);
      expect(updated.displayOrder, 0);

      await repo.deleteBudget(didi.id);
      expect((await repo.getBudgets()).map((b) => b.category), ['Viaje']);
    });

    test('two users never see or touch each other budgets', () async {
      final (a, b) = await LiveHarness.twoUsers();
      final repoA = SupabaseBudgetRepository(a.client);
      final repoB = SupabaseBudgetRepository(b.client);
      await newBudget(repoA, 'Privado');
      final mine = await byCategory(repoA, 'Privado');

      expect(await repoB.getBudgets(), isEmpty);
      await expectLater(
        repoB.updateBudget(mine.copyWith(category: 'Hackeado')),
        throwsA(isA<NotFoundFailure>()),
      );
      await expectLater(
        repoB.deleteBudget(mine.id),
        throwsA(isA<NotFoundFailure>()),
      );
      expect((await byCategory(repoA, 'Privado')).id, mine.id);
    });

    test('invalid data is a ValidationFailure and saves nothing', () async {
      final a = await LiveHarness.signUp();
      final repo = SupabaseBudgetRepository(a.client);

      await expectLater(
        newBudget(repo, 'Negativo', amount: -1),
        throwsA(isA<ValidationFailure>()),
      );
      expect(await repo.getBudgets(), isEmpty);
    });

    test(
      'a linked expense feeds current_amount and delete unlinks it',
      () async {
        final a = await LiveHarness.signUp();
        final repo = SupabaseBudgetRepository(a.client);
        final accounts = SupabaseAccountRepository(a.client);
        final txs = SupabaseTransactionRepository(a.client);
        await accounts.createAccount('Caja', 'cash', 'COP', 1000000);
        final account = (await accounts.getAccounts()).single;
        await newBudget(repo, 'Comida', amount: 400000);
        final budget = await byCategory(repo, 'Comida');

        await txs.createTransaction(
          accountId: account.id,
          amount: 125000.25,
          type: 'expense',
          category: 'Comida',
          description: 'mercado',
          date: DateTime.now().toUtc(),
          context: 'personal',
          budgetId: budget.id,
        );

        expect((await byCategory(repo, 'Comida')).currentAmount, 125000.25);

        await repo.deleteBudget(budget.id);
        expect(await repo.getBudgets(), isEmpty);
        final tx = (await txs.getTransactions()).singleWhere(
          (t) => t.description == 'mercado',
        );
        expect(tx.budgetId, isNull);
      },
    );

    test('reorder persists the new order', () async {
      final a = await LiveHarness.signUp();
      final repo = SupabaseBudgetRepository(a.client);
      for (final name in ['Uno', 'Dos', 'Tres']) {
        await newBudget(repo, name);
      }
      final before = await repo.getBudgets();
      expect(before.map((b) => b.category), ['Uno', 'Dos', 'Tres']);

      await repo.reorderBudgets([before[2], before[0], before[1]]);

      final after = await repo.getBudgets();
      expect(after.map((b) => b.category), ['Tres', 'Uno', 'Dos']);
      expect(after.map((b) => b.displayOrder), [0, 1, 2]);
    });

    test('a stale reorder is a ConflictFailure and changes nothing', () async {
      final a = await LiveHarness.signUp();
      final repo = SupabaseBudgetRepository(a.client);
      for (final name in ['Uno', 'Dos']) {
        await newBudget(repo, name);
      }
      final stale = await repo.getBudgets(); // [Uno 0, Dos 1]
      // A second device reorders first.
      await repo.reorderBudgets([stale[1], stale[0]]);

      await expectLater(
        repo.reorderBudgets([stale[0], stale[1]]),
        throwsA(isA<ConflictFailure>()),
      );
      expect((await repo.getBudgets()).map((b) => b.category), ['Dos', 'Uno']);
    });

    test('executeBudgetReorder recovers from a stale conflict once', () async {
      final a = await LiveHarness.signUp();
      final repo = SupabaseBudgetRepository(a.client);
      for (final name in ['Uno', 'Dos', 'Tres']) {
        await newBudget(repo, name);
      }
      final stale = await repo.getBudgets();
      await repo.reorderBudgets([stale[1], stale[0], stale[2]]);

      // The UI still holds the pre-reorder list and drags Tres to the top.
      final result = await executeBudgetReorder(
        repository: repo,
        budgets: stale,
        intent: BudgetReorderIntent(
          movedBudgetId: stale[2].id,
          destinationIndex: 0,
        ),
        refreshCanonical: repo.getBudgets,
      );

      expect(result.isSuccess, isTrue);
      expect(result.budgets.map((b) => b.category), ['Tres', 'Dos', 'Uno']);
      expect((await repo.getBudgets()).map((b) => b.category), [
        'Tres',
        'Dos',
        'Uno',
      ]);
    });

    test('reorder rejects a partial batch and a foreign budget', () async {
      final (a, b) = await LiveHarness.twoUsers();
      final repoA = SupabaseBudgetRepository(a.client);
      final repoB = SupabaseBudgetRepository(b.client);
      for (final name in ['Uno', 'Dos']) {
        await newBudget(repoA, name);
      }
      await newBudget(repoB, 'Ajeno');
      final mine = await repoA.getBudgets();
      final theirs = await repoB.getBudgets();

      await expectLater(
        repoA.reorderBudgets([mine[1]]),
        throwsA(isA<ValidationFailure>()),
      );
      await expectLater(
        repoA.reorderBudgets([mine[0], theirs.single]),
        throwsA(isA<ForbiddenFailure>()),
      );
      expect((await repoA.getBudgets()).map((x) => x.category), ['Uno', 'Dos']);
    });

    test('anonymous callers are rejected', () async {
      final repo = SupabaseBudgetRepository(LiveHarness.anonClient());

      await expectLater(repo.getBudgets(), throwsA(isA<DataFailure>()));
      await expectLater(
        newBudget(repo, 'Fantasma'),
        throwsA(isA<DataFailure>()),
      );
    });

    test('household budgets: members share, outsiders are rejected', () async {
      final (a, b) = await LiveHarness.twoUsers();
      final outsider = await LiveHarness.signUp();
      final householdId = await LiveAdmin.createHousehold(a.id, b.id);
      final repoA = SupabaseBudgetRepository(a.client);
      final repoB = SupabaseBudgetRepository(b.client);
      final repoC = SupabaseBudgetRepository(outsider.client);

      await newBudget(repoA, 'Hogar', amount: 900000, householdId: householdId);
      final shared = await byCategory(repoB, 'Hogar', householdId: householdId);
      expect(shared.userId, a.id);
      // Household budgets never show up in the personal list.
      expect(await repoA.getBudgets(), isEmpty);

      // The other member edits it (ACTIVE membership, not ownership).
      await repoB.updateBudget(
        shared.copyWith(limitAmount: 950000),
        householdId: householdId,
      );
      expect(
        (await byCategory(
          repoA,
          'Hogar',
          householdId: householdId,
        )).limitAmount,
        950000,
      );

      await expectLater(
        repoC.getBudgets(householdId: householdId),
        throwsA(isA<ForbiddenFailure>()),
      );
      await expectLater(
        newBudget(repoC, 'Intruso', householdId: householdId),
        throwsA(isA<ForbiddenFailure>()),
      );
      await expectLater(
        repoC.updateBudget(shared, householdId: householdId),
        throwsA(isA<NotFoundFailure>()),
      );
      await expectLater(
        repoC.deleteBudget(shared.id),
        throwsA(isA<NotFoundFailure>()),
      );

      await repoB.deleteBudget(shared.id);
      expect(await repoA.getBudgets(householdId: householdId), isEmpty);
    }, skip: LiveAdmin.skipReason);

    test('a pending household grants no access yet', () async {
      final (a, b) = await LiveHarness.twoUsers();
      final householdId = await LiveAdmin.createHousehold(
        a.id,
        b.id,
        status: 'pending',
      );
      final repoB = SupabaseBudgetRepository(b.client);

      await expectLater(
        repoB.getBudgets(householdId: householdId),
        throwsA(isA<ForbiddenFailure>()),
      );
      await expectLater(
        newBudget(repoB, 'Antes de tiempo', householdId: householdId),
        throwsA(isA<ForbiddenFailure>()),
      );
    }, skip: LiveAdmin.skipReason);

    test('household reorder: stale conflict between two members', () async {
      final (a, b) = await LiveHarness.twoUsers();
      final outsider = await LiveHarness.signUp();
      final householdId = await LiveAdmin.createHousehold(a.id, b.id);
      final repoA = SupabaseBudgetRepository(a.client);
      final repoB = SupabaseBudgetRepository(b.client);
      for (final name in ['Uno', 'Dos']) {
        await newBudget(repoA, name, householdId: householdId);
      }
      final staleForA = await repoA.getBudgets(householdId: householdId);
      final seenByB = await repoB.getBudgets(householdId: householdId);
      expect(seenByB.map((x) => x.category), ['Uno', 'Dos']);

      // B reorders first.
      await repoB.reorderBudgets([
        seenByB[1],
        seenByB[0],
      ], householdId: householdId);

      await expectLater(
        repoA.reorderBudgets([
          staleForA[1],
          staleForA[0],
        ], householdId: householdId),
        throwsA(isA<ConflictFailure>()),
      );
      expect(
        (await repoA.getBudgets(
          householdId: householdId,
        )).map((x) => x.category),
        ['Dos', 'Uno'],
      );

      await expectLater(
        SupabaseBudgetRepository(
          outsider.client,
        ).reorderBudgets(seenByB, householdId: householdId),
        throwsA(isA<ForbiddenFailure>()),
      );
    }, skip: LiveAdmin.skipReason);
  }, skip: LiveHarness.skipReason);

  group('Supabase budget configs against the local stack', () {
    test('none yet, then upsert and read back (same row on update)', () async {
      final a = await LiveHarness.signUp();
      final repo = SupabaseBudgetConfigRepository(a.client);

      final empty = await repo.getConfig('personal');
      expect(empty.id, '');
      expect(empty.pctExpense, 50);

      final saved = await repo.upsertConfig(config(incomeA: 4500000.5));
      expect(saved.id, isNotEmpty);
      expect(saved.userId, a.id);
      expect(saved.householdId, isNull);

      final read = await repo.getConfig('personal');
      expect(read.id, saved.id);
      expect(read.incomeA, 4500000.5);

      final again = await repo.upsertConfig(
        config(expense: 60, savings: 20, investment: 20),
      );
      expect(again.id, saved.id);
      expect((await repo.getConfig('personal')).pctExpense, 60);
    });

    test(
      'percentages must sum to 100 and nothing is saved otherwise',
      () async {
        final a = await LiveHarness.signUp();
        final repo = SupabaseBudgetConfigRepository(a.client);
        await repo.upsertConfig(config());

        await expectLater(
          repo.upsertConfig(config(expense: 60, savings: 30, investment: 20)),
          throwsA(
            isA<ValidationFailure>().having(
              (f) => f.message,
              'message',
              contains('100'),
            ),
          ),
        );
        final read = await repo.getConfig('personal');
        expect(read.pctExpense, 50);
        expect(read.pctSavings, 30);
        expect(read.pctInvestment, 20);
      },
    );

    test(
      'kept as before: individual pct and custom split are not range-checked',
      () async {
        // User decision 2026-10-13: exact Go parity. Only the sum rule rejects.
        final a = await LiveHarness.signUp();
        final repo = SupabaseBudgetConfigRepository(a.client);

        final saved = await repo.upsertConfig(
          config(expense: -10, savings: 60, investment: 50, splitA: 1.4),
        );

        expect(saved.pctExpense, -10);
        expect(saved.pctInvestment, 50);
        expect(saved.customSplitA, 1.4);
      },
    );

    test('each user has an independent personal config', () async {
      final (a, b) = await LiveHarness.twoUsers();
      final repoA = SupabaseBudgetConfigRepository(a.client);
      final repoB = SupabaseBudgetConfigRepository(b.client);

      await repoA.upsertConfig(config(incomeA: 1111111));

      expect((await repoB.getConfig('personal')).id, '');
      final savedB = await repoB.upsertConfig(config(incomeA: 2222222));
      expect(savedB.userId, b.id);
      expect((await repoA.getConfig('personal')).incomeA, 1111111);
    });

    test('anonymous callers are rejected', () async {
      final repo = SupabaseBudgetConfigRepository(LiveHarness.anonClient());

      await expectLater(
        repo.getConfig('personal'),
        throwsA(isA<DataFailure>()),
      );
      await expectLater(
        repo.upsertConfig(config()),
        throwsA(isA<DataFailure>()),
      );
    });

    test(
      'household config: members share it, outsiders are rejected',
      () async {
        final (a, b) = await LiveHarness.twoUsers();
        final outsider = await LiveHarness.signUp();
        final householdId = await LiveAdmin.createHousehold(a.id, b.id);
        final repoA = SupabaseBudgetConfigRepository(a.client);
        final repoB = SupabaseBudgetConfigRepository(b.client);
        final repoC = SupabaseBudgetConfigRepository(outsider.client);

        expect(
          (await repoA.getConfig('household', householdId: householdId)).id,
          '',
        );
        final saved = await repoA.upsertConfig(
          config(householdId: householdId, incomeA: 3000000),
        );
        expect(saved.householdId, householdId);
        expect(saved.userId, isNull);

        final seenByB = await repoB.getConfig(
          'household',
          householdId: householdId,
        );
        expect(seenByB.id, saved.id);
        expect(seenByB.incomeA, 3000000);

        // The other member overwrites the SAME row.
        final byB = await repoB.upsertConfig(
          config(householdId: householdId, incomeA: 3500000),
        );
        expect(byB.id, saved.id);

        await expectLater(
          repoC.getConfig('household', householdId: householdId),
          throwsA(isA<ForbiddenFailure>()),
        );
        await expectLater(
          repoC.upsertConfig(config(householdId: householdId)),
          throwsA(isA<ForbiddenFailure>()),
        );
        expect(
          (await repoA.getConfig(
            'household',
            householdId: householdId,
          )).incomeA,
          3500000,
        );
      },
      skip: LiveAdmin.skipReason,
    );
  }, skip: LiveHarness.skipReason);
}
