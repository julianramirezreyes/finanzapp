import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/postgrest_failure_mapper.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/history/data/supabase_history_repository.dart';
import 'package:finanzapp_v2/features/transactions/data/supabase_transaction_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/live_admin.dart';
import 'support/live_harness.dart';

/// Live checks of the history slice against the LOCAL stack.
///
/// Needs `supabase start` + migrations applied (`supabase db reset`, through
/// 045) and `--dart-define-from-file=env/local.json`. Transactions are created
/// through the repositories themselves (the transaction RPCs); only the
/// household fixture uses `LiveAdmin` (needs SUPABASE_DB_CONTAINER). Fixed
/// dates keep the figures independent of today. Never part of default
/// `flutter test`.
void main() {
  Future<Object?> failure(Future<dynamic> call) async {
    try {
      await call;
    } catch (e) {
      return e is DataFailure ? e : mapPostgrestError(e);
    }
    return null;
  }

  /// A user's accounts plus a way to add transactions on them. Opening
  /// balances are 0 because a non-zero one creates an "Initial Balance"
  /// income transaction dated now.
  Future<({String cash, String savings, SupabaseTransactionRepository txs})>
  setup(LiveUser u) async {
    final accounts = SupabaseAccountRepository(u.client);
    await accounts.createAccount('Caja', 'cash', 'COP', 0);
    await accounts.createAccount('Ahorro', 'savings', 'COP', 0);
    final all = await accounts.getAccounts();
    return (
      cash: all.singleWhere((a) => a.name == 'Caja').id,
      savings: all.singleWhere((a) => a.name == 'Ahorro').id,
      txs: SupabaseTransactionRepository(u.client),
    );
  }

  Future<void> add(
    SupabaseTransactionRepository txs,
    String accountId,
    String type,
    double amount,
    DateTime date, {
    String description = 'live',
    String context = 'personal',
    String? householdId,
    String? destinationAccountId,
    bool excludeFromBalance = false,
    bool paidWithCreditCard = false,
    String? vaultCardId,
  }) => txs.createTransaction(
    accountId: accountId,
    amount: amount,
    type: type,
    category: type == 'income' ? 'Salario' : 'Comida',
    description: description,
    date: date,
    context: context,
    householdId: householdId,
    destinationAccountId: destinationAccountId,
    excludeFromBalance: excludeFromBalance,
    paidWithCreditCard: paidWithCreditCard,
    vaultCardId: vaultCardId,
  );

  /// June 2026 for [u]: income 1,000,000; personal expense 200,000.25;
  /// household expense 50,000; a card purchase 80,000 and an expense
  /// excluded from balance 30,000 (both left out of the expense figures);
  /// a transfer of 100,000.
  Future<String> seedJune(LiveUser u, {required String householdId}) async {
    final s = await setup(u);
    final card = await LiveAdmin.createCard(s.cash);
    await add(
      s.txs,
      s.cash,
      'income',
      1000000,
      DateTime.utc(2026, 6, 10, 12),
      description: 'salario',
    );
    await add(
      s.txs,
      s.cash,
      'expense',
      200000.25,
      DateTime.utc(2026, 6, 11, 12),
      description: 'mercado',
    );
    await add(
      s.txs,
      s.cash,
      'expense',
      50000,
      DateTime.utc(2026, 6, 12, 12),
      description: 'servicios hogar',
      context: 'household',
      householdId: householdId,
    );
    await add(
      s.txs,
      s.cash,
      'expense',
      80000,
      DateTime.utc(2026, 6, 13, 12),
      description: 'tv a credito',
      paidWithCreditCard: true,
      vaultCardId: card,
    );
    await add(
      s.txs,
      s.cash,
      'expense',
      30000,
      DateTime.utc(2026, 6, 14, 12),
      description: 'fuera de balance',
      excludeFromBalance: true,
    );
    await add(
      s.txs,
      s.cash,
      'transfer',
      100000,
      DateTime.utc(2026, 6, 15, 12),
      description: 'ahorro',
      destinationAccountId: s.savings,
    );
    return s.cash;
  }

  group('Supabase history against the local stack', () {
    test('personal month: every figure, count and newest-first rows', () async {
      final a = await LiveHarness.signUp();
      final b = await LiveHarness.signUp();
      final householdId = await LiveAdmin.createHousehold(a.id, b.id);
      await seedJune(a, householdId: householdId);

      final s = await SupabaseHistoryRepository(
        a.client,
      ).getPersonalHistory(month: 6, year: 2026);

      expect(s.totalIncome, 1000000);
      expect(s.totalExpense, 250000.25);
      expect(s.expensePersonal, 200000.25);
      expect(s.expenseHousehold, 50000);
      expect(s.balance, 749999.75);
      expect(
        s.movements,
        1000000 + 250000.25 + 2 * 100000,
        reason: 'income + counted expenses + 2 x transfer',
      );
      expect(s.count, 6, reason: 'every row of the month, also left-out ones');
      expect(s.transactions.map((t) => (t as Map)['description']), [
        'ahorro',
        'fuera de balance',
        'tv a credito',
        'servicios hogar',
        'mercado',
        'salario',
      ], reason: 'newest first');
    }, skip: LiveAdmin.skipReason);

    test('yearly summary numbers and the personal / household split', () async {
      final a = await LiveHarness.signUp();
      final b = await LiveHarness.signUp();
      final householdId = await LiveAdmin.createHousehold(a.id, b.id);
      final cash = await seedJune(a, householdId: householdId);
      final txs = SupabaseTransactionRepository(a.client);
      await add(
        txs,
        cash,
        'income',
        500000,
        DateTime.utc(2026, 3, 5, 12),
        context: 'household',
        householdId: householdId,
      );
      await add(txs, cash, 'expense', 70000, DateTime.utc(2025, 12, 31, 12));
      final repo = SupabaseHistoryRepository(a.client);

      final y = await repo.getYearlySummary(year: 2026);

      expect(y.totalIncome, 1500000);
      expect(y.personalIncome, 1000000);
      expect(y.householdIncome, 500000);
      expect(y.totalExpense, 250000.25);
      expect(y.personalExpense, 200000.25);
      expect(y.householdExpense, 50000);
      expect(y.balance, 1249999.75);
      expect(
        (await repo.getYearlySummary(year: 2025)).totalExpense,
        70000,
        reason: 'the 2025 row stays out of 2026',
      );
    }, skip: LiveAdmin.skipReason);

    test('month boundary follows America/Bogota, not UTC', () async {
      final a = await LiveHarness.signUp();
      final s = await setup(a);
      // 04:30 UTC on June 1 is 23:30 on May 31 in Bogota; 05:00 UTC is June 1.
      await add(
        s.txs,
        s.cash,
        'expense',
        1000,
        DateTime.utc(2026, 6, 1, 4, 30),
        description: 'may-end',
      );
      await add(
        s.txs,
        s.cash,
        'expense',
        2000,
        DateTime.utc(2026, 6, 1, 5),
        description: 'june-start',
      );
      // 04:30 UTC on Jan 1 is Dec 31 in Bogota: still the previous year.
      await add(
        s.txs,
        s.cash,
        'income',
        7000,
        DateTime.utc(2026, 1, 1, 4, 30),
        description: 'year-end',
      );
      final repo = SupabaseHistoryRepository(a.client);

      final may = await repo.getPersonalHistory(month: 5, year: 2026);
      final june = await repo.getPersonalHistory(month: 6, year: 2026);

      expect(may.transactions.map((t) => (t as Map)['description']), [
        'may-end',
      ]);
      expect(june.transactions.map((t) => (t as Map)['description']), [
        'june-start',
      ]);
      expect(june.totalExpense, 2000);
      final y2026 = await repo.getYearlySummary(year: 2026);
      final y2025 = await repo.getYearlySummary(year: 2025);
      expect(y2026.totalIncome, 0);
      expect(y2025.totalIncome, 7000);
    });

    test('omitted month and year default to the current period', () async {
      final a = await LiveHarness.signUp();
      final s = await setup(a);
      await add(
        s.txs,
        s.cash,
        'expense',
        1234,
        DateTime.now().toUtc(),
        description: 'now',
      );
      final repo = SupabaseHistoryRepository(a.client);

      final month = await repo.getPersonalHistory();
      final year = await repo.getYearlySummary();

      expect(month.transactions.map((t) => (t as Map)['description']), ['now']);
      expect(month.totalExpense, 1234);
      expect(year.totalExpense, 1234);
    });

    test('two users never see each other rows or totals', () async {
      final a = await LiveHarness.signUp();
      final b = await LiveHarness.signUp();
      final householdId = await LiveAdmin.createHousehold(a.id, b.id);
      await seedJune(a, householdId: householdId);
      final sb = await setup(b);
      await add(
        sb.txs,
        sb.cash,
        'expense',
        999,
        DateTime.utc(2026, 6, 20, 12),
        description: 'b-household',
        context: 'household',
        householdId: householdId,
      );
      final repoA = SupabaseHistoryRepository(a.client);
      final repoB = SupabaseHistoryRepository(b.client);

      final seenByB = await repoB.getPersonalHistory(month: 6, year: 2026);
      final seenByA = await repoA.getPersonalHistory(month: 6, year: 2026);

      expect(seenByB.transactions.map((t) => (t as Map)['description']), [
        'b-household',
      ], reason: 'the partner household row is not in the other history');
      expect(seenByB.totalExpense, 999);
      expect(seenByA.count, 6);
      expect(seenByA.expenseHousehold, 50000);
      final yb = await repoB.getYearlySummary(year: 2026);
      expect(yb.totalExpense, 999);
      expect(yb.totalIncome, 0);
    }, skip: LiveAdmin.skipReason);

    test('a user with no rows gets an all-zero summary', () async {
      final u = await LiveHarness.signUp();
      final repo = SupabaseHistoryRepository(u.client);

      final s = await repo.getPersonalHistory(month: 6, year: 2026);
      final y = await repo.getYearlySummary(year: 2026);

      expect(s.count, 0);
      expect(s.transactions, isEmpty);
      expect(s.totalIncome + s.totalExpense + s.movements + s.balance, 0);
      expect(y.totalIncome + y.totalExpense + y.balance, 0);
    });

    test('own household rows stay after the household is closed', () async {
      final a = await LiveHarness.signUp();
      final b = await LiveHarness.signUp();
      final householdId = await LiveAdmin.createHousehold(a.id, b.id);
      await seedJune(a, householdId: householdId);
      final repo = SupabaseHistoryRepository(a.client);
      final before = await repo.getPersonalHistory(month: 6, year: 2026);

      await LiveAdmin.sql(
        "update public.finanzapp_households set status = 'closed', "
        "closed_at = now() where id = '$householdId'",
      );

      final after = await repo.getPersonalHistory(month: 6, year: 2026);
      final year = await repo.getYearlySummary(year: 2026);
      expect(after.count, before.count);
      expect(after.expenseHousehold, 50000);
      expect(after.totalExpense, before.totalExpense);
      expect(year.householdExpense, 50000);
    }, skip: LiveAdmin.skipReason);

    test('out-of-range month or year is a ValidationFailure', () async {
      final u = await LiveHarness.signUp();
      final repo = SupabaseHistoryRepository(u.client);

      for (final (m, y) in [(0, 2026), (13, 2026), (6, 1899), (6, 2201)]) {
        expect(
          await failure(repo.getPersonalHistory(month: m, year: y)),
          isA<ValidationFailure>(),
          reason: 'month $m year $y',
        );
      }
      for (final y in [1899, 2201]) {
        expect(
          await failure(repo.getYearlySummary(year: y)),
          isA<ValidationFailure>(),
          reason: 'yearly $y',
        );
      }
      expect(await repo.getPersonalHistory(month: 12, year: 2200), isNotNull);
      expect(await repo.getYearlySummary(year: 1900), isNotNull);
    });

    test('anon cannot call the history rpcs', () async {
      final anon = LiveHarness.anonClient();

      expect(
        await failure(
          anon.rpc<dynamic>(
            'fz_personal_history',
            params: {'p_month': 6, 'p_year': 2026},
          ),
        ),
        isA<ForbiddenFailure>(),
      );
      expect(
        await failure(
          anon.rpc<dynamic>('fz_yearly_summary', params: {'p_year': 2026}),
        ),
        isA<ForbiddenFailure>(),
      );
    });

    test('the client cannot pass a user id to read another history', () async {
      final a = await LiveHarness.signUp();
      final b = await LiveHarness.signUp();

      final error = await failure(
        a.client.rpc<dynamic>(
          'fz_personal_history',
          params: {'p_month': 6, 'p_year': 2026, 'p_user_id': b.id},
        ),
      );

      expect(error, isA<DataFailure>());
    });
  }, skip: LiveHarness.skipReason);
}
