import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/transactions/data/supabase_transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/live_admin.dart';
import 'support/live_harness.dart';

/// Live checks of the transactions slice against the LOCAL stack.
///
/// Needs `supabase start` + migrations applied (`supabase db reset`) and
/// `--dart-define-from-file=env/local.json`. Tests that need privileged
/// fixtures (vault card, household, settled period) also need
/// `SUPABASE_DB_CONTAINER`. Never part of default `flutter test`.
void main() {
  Future<Account> newAccount(
    SupabaseAccountRepository accounts,
    String name, {
    String type = 'cash',
    double balance = 1000000,
  }) async {
    await accounts.createAccount(name, type, 'COP', balance);
    return (await accounts.getAccounts()).singleWhere((a) => a.name == name);
  }

  Future<double> balanceOf(
    SupabaseAccountRepository accounts,
    String id,
  ) async =>
      (await accounts.getAccounts()).singleWhere((a) => a.id == id).balance;

  Future<void> expense(
    SupabaseTransactionRepository txs,
    String accountId,
    double amount, {
    String description = 'gasto',
    DateTime? date,
    String context = 'personal',
    String? householdId,
  }) => txs.createTransaction(
    accountId: accountId,
    amount: amount,
    type: 'expense',
    category: 'Comida',
    description: description,
    date: date ?? DateTime.now().toUtc(),
    context: context,
    householdId: householdId,
  );

  group('Supabase transactions against the local stack', () {
    test(
      'create expense and income move the balance through the trigger',
      () async {
        final a = await LiveHarness.signUp();
        final accounts = SupabaseAccountRepository(a.client);
        final txs = SupabaseTransactionRepository(a.client);
        final acc = await newAccount(accounts, 'Caja');

        await expense(txs, acc.id, 250000.5, description: 'mercado');
        expect(await balanceOf(accounts, acc.id), 749999.5);

        await txs.createTransaction(
          accountId: acc.id,
          amount: 100000,
          type: 'income',
          category: 'Salario',
          description: 'bono',
          date: DateTime.now().toUtc(),
          context: 'personal',
        );
        expect(await balanceOf(accounts, acc.id), 849999.5);

        final list = await txs.getTransactions();
        // Initial Balance income + the two created above, newest first.
        expect(
          list.map((t) => t.description),
          containsAll(['mercado', 'bono']),
        );
        expect(list.length, 3);
        final mercado = list.singleWhere((t) => t.description == 'mercado');
        expect(mercado.amount, 250000.5);
        expect(mercado.type, 'expense');
        expect(mercado.context, 'personal');
      },
    );

    test('transfer moves money between two own accounts', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final txs = SupabaseTransactionRepository(a.client);
      final from = await newAccount(accounts, 'Origen', balance: 500000);
      final to = await newAccount(accounts, 'Destino', balance: 100000);

      await txs.createTransaction(
        accountId: from.id,
        amount: 150000,
        type: 'transfer',
        category: 'Transferencia',
        description: 'ahorro',
        date: DateTime.now().toUtc(),
        context: 'personal',
        destinationAccountId: to.id,
      );

      expect(await balanceOf(accounts, from.id), 350000);
      expect(await balanceOf(accounts, to.id), 250000);
    });

    test('update re-balances and delete restores the balance', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final txs = SupabaseTransactionRepository(a.client);
      final acc = await newAccount(accounts, 'Caja');
      await expense(txs, acc.id, 100000, description: 'editable');
      Transaction find(List<Transaction> l) =>
          l.singleWhere((t) => t.description == 'editable');
      final created = find(await txs.getTransactions());
      expect(await balanceOf(accounts, acc.id), 900000);

      await txs.updateTransaction(created.copyWith(amount: 40000));
      expect(await balanceOf(accounts, acc.id), 960000);
      expect(find(await txs.getTransactions()).amount, 40000);

      await txs.deleteTransaction(created.id);
      expect(await balanceOf(accounts, acc.id), 1000000);
      expect(
        (await txs.getTransactions()).where((t) => t.id == created.id),
        isEmpty,
      );
    });

    test('list honors date range, limit and newest-first order', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final txs = SupabaseTransactionRepository(a.client);
      final acc = await newAccount(accounts, 'Caja');
      for (final (i, day) in [3, 10, 20].indexed) {
        await expense(
          txs,
          acc.id,
          1000.0 * (i + 1),
          description: 'dia $day',
          date: DateTime.utc(2024, 5, day, 15),
        );
      }

      final range = await txs.getTransactions(
        startDate: DateTime.utc(2024, 5, 5),
        endDate: DateTime.utc(2024, 5, 25),
      );
      expect(range.map((t) => t.description), ['dia 20', 'dia 10']);

      final limited = await txs.getTransactions(
        startDate: DateTime.utc(2024, 5, 1),
        endDate: DateTime.utc(2024, 5, 31),
        limit: 1,
      );
      expect(limited.single.description, 'dia 20');
    });

    test('two users never see or touch each other transactions', () async {
      final (a, b) = await LiveHarness.twoUsers();
      final accountsA = SupabaseAccountRepository(a.client);
      final txsA = SupabaseTransactionRepository(a.client);
      final txsB = SupabaseTransactionRepository(b.client);
      final accA = await newAccount(accountsA, 'Privada');
      await expense(txsA, accA.id, 1000, description: 'secreto');
      final aTx = (await txsA.getTransactions()).singleWhere(
        (t) => t.description == 'secreto',
      );

      expect(await txsB.getTransactions(), isEmpty);
      await expectLater(
        txsB.updateTransaction(aTx.copyWith(amount: 1)),
        throwsA(isA<NotFoundFailure>()),
      );
      await expectLater(
        txsB.deleteTransaction(aTx.id),
        throwsA(isA<NotFoundFailure>()),
      );
      await expectLater(
        txsB.createTransaction(
          accountId: accA.id,
          amount: 1,
          type: 'expense',
          category: 'x',
          description: 'intruso',
          date: DateTime.now().toUtc(),
          context: 'personal',
        ),
        throwsA(isA<NotFoundFailure>()),
      );
      // A's data is untouched.
      expect(await balanceOf(accountsA, accA.id), 1000000 - 1000);
    });

    test(
      'invalid input is a ValidationFailure with the server message',
      () async {
        final a = await LiveHarness.signUp();
        final accounts = SupabaseAccountRepository(a.client);
        final txs = SupabaseTransactionRepository(a.client);
        final acc = await newAccount(accounts, 'Caja');

        await expectLater(
          txs.createTransaction(
            accountId: acc.id,
            amount: 0,
            type: 'expense',
            category: 'x',
            description: '',
            date: DateTime.now().toUtc(),
            context: 'personal',
          ),
          throwsA(
            isA<ValidationFailure>().having(
              (f) => f.message,
              'message',
              'El monto debe ser mayor a cero',
            ),
          ),
        );
      },
    );

    test('anon cannot call the transaction rpcs or read the table', () async {
      final anon = LiveHarness.anonClient();
      Future<Object?> failure(Future<dynamic> call) async {
        try {
          await call;
          return null;
        } catch (e) {
          return e;
        }
      }

      final read = await failure(
        anon.from('finanzapp_transactions').select('id'),
      );
      final list = await failure(
        anon.rpc<dynamic>('fz_list_transactions', params: {'p_limit': 5}),
      );
      final create = await failure(
        anon.rpc<dynamic>(
          'fz_create_transaction',
          params: {'p': <String, dynamic>{}},
        ),
      );
      for (final e in [read, list, create]) {
        expect(e, isNotNull);
      }
      // Direct writes are not granted to authenticated either.
      final a = await LiveHarness.signUp();
      final direct = await failure(
        a.client.from('finanzapp_transactions').insert({'amount': 1}),
      );
      expect(direct, isNotNull);
    });

    test(
      'pay credit card: debt 500k, pay 200k -> debt 300k, source 800k',
      () async {
        final a = await LiveHarness.signUp();
        final accounts = SupabaseAccountRepository(a.client);
        final txs = SupabaseTransactionRepository(a.client);
        final source = await newAccount(accounts, 'Fuente', balance: 1000000);
        final cardId = await LiveAdmin.createCard(source.id);

        await txs.createTransaction(
          accountId: source.id,
          amount: 500000,
          type: 'expense',
          category: 'Compras',
          description: 'tv',
          date: DateTime.now().toUtc(),
          context: 'personal',
          paidWithCreditCard: true,
          vaultCardId: cardId,
          installments: 12,
        );
        expect(await LiveAdmin.cardDebt(cardId), 500000);
        expect(await balanceOf(accounts, source.id), 1000000);

        await txs.payCreditCard(
          vaultCardId: cardId,
          amount: 200000,
          accountId: source.id,
          date: DateTime.now().toUtc(),
        );

        expect(await LiveAdmin.cardDebt(cardId), 300000);
        expect(await balanceOf(accounts, source.id), 800000);
        final payment = (await txs.getTransactions()).singleWhere(
          (t) => t.category == 'Pago Tarjeta',
        );
        expect(payment.vaultCardId, cardId);
        expect(payment.amount, 200000);
      },
      skip: LiveAdmin.skipReason,
    );

    test('pay credit card rejects a card of another user', () async {
      final (a, b) = await LiveHarness.twoUsers();
      final accountsA = SupabaseAccountRepository(a.client);
      final accountsB = SupabaseAccountRepository(b.client);
      final accA = await newAccount(accountsA, 'A fuente');
      final accB = await newAccount(accountsB, 'B fuente');
      final cardB = await LiveAdmin.createCard(accB.id);

      await expectLater(
        SupabaseTransactionRepository(a.client).payCreditCard(
          vaultCardId: cardB,
          amount: 1000,
          accountId: accA.id,
          date: DateTime.now().toUtc(),
        ),
        throwsA(isA<ForbiddenFailure>()),
      );
      expect(await balanceOf(accountsA, accA.id), 1000000);
    }, skip: LiveAdmin.skipReason);

    test('household: active member reads, outsider is forbidden', () async {
      final a = await LiveHarness.signUp();
      final b = await LiveHarness.signUp();
      final c = await LiveHarness.signUp();
      final householdId = await LiveAdmin.createHousehold(a.id, b.id);
      final accountsA = SupabaseAccountRepository(a.client);
      final accA = await newAccount(accountsA, 'Hogar A');
      final txsA = SupabaseTransactionRepository(a.client);
      await expense(
        txsA,
        accA.id,
        45000,
        description: 'mercado hogar',
        context: 'household',
        householdId: householdId,
      );

      final seenByB = await SupabaseTransactionRepository(
        b.client,
      ).getHouseholdTransactions(householdId);
      expect(seenByB.single.description, 'mercado hogar');
      expect(seenByB.single.householdId, householdId);

      await expectLater(
        SupabaseTransactionRepository(
          c.client,
        ).getHouseholdTransactions(householdId),
        throwsA(isA<ForbiddenFailure>()),
      );
      // The partner reads but cannot edit or delete (owner only).
      await expectLater(
        SupabaseTransactionRepository(
          b.client,
        ).deleteTransaction(seenByB.single.id),
        throwsA(isA<NotFoundFailure>()),
      );
    }, skip: LiveAdmin.skipReason);

    test('a settled period rejects create, update and delete', () async {
      final a = await LiveHarness.signUp();
      final b = await LiveHarness.signUp();
      final householdId = await LiveAdmin.createHousehold(a.id, b.id);
      final accounts = SupabaseAccountRepository(a.client);
      final acc = await newAccount(accounts, 'Hogar');
      final txs = SupabaseTransactionRepository(a.client);
      final date = DateTime.utc(2025, 3, 10, 15);
      await expense(
        txs,
        acc.id,
        1000,
        description: 'antes de liquidar',
        context: 'household',
        householdId: householdId,
        date: date,
      );
      final tx = (await txs.getHouseholdTransactions(householdId)).single;

      await LiveAdmin.setPeriodsStatus(householdId, 'settled');

      await expectLater(
        expense(
          txs,
          acc.id,
          1,
          description: 'tarde',
          context: 'household',
          householdId: householdId,
          date: date,
        ),
        throwsA(isA<PeriodClosedFailure>()),
      );
      await expectLater(
        txs.updateTransaction(tx.copyWith(amount: 2)),
        throwsA(isA<PeriodClosedFailure>()),
      );
      await expectLater(
        txs.deleteTransaction(tx.id),
        throwsA(isA<PeriodClosedFailure>()),
      );
      // Nothing changed.
      expect(
        (await txs.getHouseholdTransactions(householdId)).single.amount,
        1000,
      );
    }, skip: LiveAdmin.skipReason);
  }, skip: LiveHarness.skipReason);
}
