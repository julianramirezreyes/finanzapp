import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/postgrest_failure_mapper.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/live_harness.dart';

/// Live checks of the accounts + pockets slice against the LOCAL stack.
///
/// Needs `supabase start` + migrations applied (`supabase db reset`) and
/// `--dart-define-from-file=env/local.json`. Never part of default
/// `flutter test`.
void main() {
  Future<Account> find(SupabaseAccountRepository repo, String name) async =>
      (await repo.getAccounts()).singleWhere((a) => a.name == name);

  group('Supabase accounts and pockets against the local stack', () {
    test(
      'create (non-credit): the initial balance transaction lands',
      () async {
        final a = await LiveHarness.signUp();
        final repo = SupabaseAccountRepository(a.client);

        await repo.createAccount('Ahorros', 'savings', 'COP', 1250000.5);

        final account = await find(repo, 'Ahorros');
        expect(account.balance, 1250000.5);
        expect(account.type, 'savings');
        expect(account.currency, 'COP');
        expect(account.includeInNetWorth, isTrue);
      },
    );

    test(
      'create (credit): the initial balance is a negative balance',
      () async {
        final a = await LiveHarness.signUp();
        final repo = SupabaseAccountRepository(a.client);

        await repo.createAccount(
          'Visa',
          'credit',
          'COP',
          300000,
          includeInNetWorth: false,
        );

        final account = await find(repo, 'Visa');
        expect(account.balance, -300000);
        expect(account.includeInNetWorth, isFalse);
      },
    );

    test('two users never see or touch each other accounts', () async {
      final (a, b) = await LiveHarness.twoUsers();
      final repoA = SupabaseAccountRepository(a.client);
      final repoB = SupabaseAccountRepository(b.client);
      await repoA.createAccount('Privada', 'cash', 'COP', 100);
      final aAccount = await find(repoA, 'Privada');

      expect(await repoB.getAccounts(), isEmpty);
      await expectLater(
        repoB.updateAccount(aAccount.copyWith(name: 'Hack')),
        throwsA(isA<NotFoundFailure>()),
      );
      await expectLater(
        repoB.deleteAccount(aAccount.id),
        throwsA(isA<NotFoundFailure>()),
      );
      await expectLater(
        repoB.getAccountWithPockets(aAccount.id),
        throwsA(isA<NotFoundFailure>()),
      );
      await expectLater(
        repoB.getDebtSummary(aAccount.id),
        throwsA(isA<NotFoundFailure>()),
      );
      expect((await find(repoA, 'Privada')).name, 'Privada');
    });

    test('update changes the editable fields and keeps the balance', () async {
      final a = await LiveHarness.signUp();
      final repo = SupabaseAccountRepository(a.client);
      await repo.createAccount('Vieja', 'cash', 'COP', 500);
      final account = await find(repo, 'Vieja');

      await repo.updateAccount(
        account.copyWith(name: 'Nueva', type: 'savings', cutoffDay: 20),
      );

      final updated = await find(repo, 'Nueva');
      expect(updated.type, 'savings');
      expect(updated.cutoffDay, 20);
      expect(updated.balance, 500);
    });

    test(
      'delete is soft: the account disappears, a second delete fails',
      () async {
        final a = await LiveHarness.signUp();
        final repo = SupabaseAccountRepository(a.client);
        await repo.createAccount('Borrar', 'cash', 'COP', 0);
        final account = await find(repo, 'Borrar');

        await repo.deleteAccount(account.id);

        expect(await repo.getAccounts(), isEmpty);
        await expectLater(
          repo.deleteAccount(account.id),
          throwsA(isA<NotFoundFailure>()),
        );
      },
    );

    test('reorder persists the new display order', () async {
      final a = await LiveHarness.signUp();
      final repo = SupabaseAccountRepository(a.client);
      for (final name in ['Uno', 'Dos', 'Tres']) {
        await repo.createAccount(name, 'cash', 'COP', 0);
      }
      final created = await repo.getAccounts();
      expect(created.map((x) => x.name), ['Uno', 'Dos', 'Tres']);

      await repo.reorderAccounts([created[2], created[0], created[1]]);

      expect((await repo.getAccounts()).map((x) => x.name), [
        'Tres',
        'Uno',
        'Dos',
      ]);
    });

    test(
      'debt summary: zero for a fresh card, rejected for non-credit',
      () async {
        final a = await LiveHarness.signUp();
        final repo = SupabaseAccountRepository(a.client);
        await repo.createAccount('Tarjeta', 'credit', 'COP', 0);
        await repo.createAccount('Efectivo', 'cash', 'COP', 0);
        final card = await find(repo, 'Tarjeta');
        final cash = await find(repo, 'Efectivo');

        final summary = await repo.getDebtSummary(card.id);

        expect(summary['total_debt'], 0);
        expect(summary['month_debt'], 0);
        expect(summary.containsKey('days_until_cutoff'), isTrue);
        await expectLater(
          repo.getDebtSummary(cash.id),
          throwsA(isA<ValidationFailure>()),
        );
      },
    );

    test('pockets: deposit, withdraw, errors, rename and delete', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final pockets = SupabasePocketRepository(a.client);
      await accounts.createAccount('Banco', 'savings', 'COP', 1000);
      final account = await find(accounts, 'Banco');

      final pocket = await pockets.createPocket(account.id, 'Viaje', 0);
      expect(pocket.balance, 0);
      expect(pocket.createdAt!.isUtc, isTrue);

      var moved = await pockets.deposit(account.id, pocket.id, 400.25);
      expect(moved.balance, 400.25);
      expect((await find(accounts, 'Banco')).balance, 599.75);

      moved = await pockets.withdraw(account.id, pocket.id, 100);
      expect(moved.balance, 300.25);
      expect((await find(accounts, 'Banco')).balance, 699.75);

      await expectLater(
        pockets.withdraw(account.id, pocket.id, 300.26),
        throwsA(isA<ValidationFailure>()),
      );
      await expectLater(
        pockets.deposit(account.id, pocket.id, 700),
        throwsA(isA<ValidationFailure>()),
      );
      await expectLater(
        pockets.deposit(account.id, pocket.id, 0),
        throwsA(isA<ValidationFailure>()),
      );
      expect((await find(accounts, 'Banco')).balance, 699.75);

      final renamed = await pockets.updatePocket(account.id, pocket.id, 'Casa');
      expect(renamed.name, 'Casa');
      expect(renamed.balance, 300.25);

      final withPockets = await accounts.getAccountWithPockets(account.id);
      expect(withPockets['total_value'], 1000);
      expect(
        AccountWithPockets.fromJson(withPockets).pockets.single.name,
        'Casa',
      );

      await pockets.deletePocket(account.id, pocket.id);

      expect((await find(accounts, 'Banco')).balance, 1000);
      expect(await pockets.getPockets(account.id), isEmpty);
      await expectLater(
        pockets.deletePocket(account.id, pocket.id),
        throwsA(isA<NotFoundFailure>()),
      );
    });

    test(
      'pocket initial balance does not debit the account (Go parity)',
      () async {
        final a = await LiveHarness.signUp();
        final accounts = SupabaseAccountRepository(a.client);
        final pockets = SupabasePocketRepository(a.client);
        await accounts.createAccount('Banco', 'savings', 'COP', 1000);
        final account = await find(accounts, 'Banco');

        final pocket = await pockets.createPocket(account.id, 'Bono', 250);

        expect(pocket.balance, 250);
        expect((await find(accounts, 'Banco')).balance, 1000);
      },
    );

    test('a user cannot see or move pockets of another user', () async {
      final (a, b) = await LiveHarness.twoUsers();
      final accountsA = SupabaseAccountRepository(a.client);
      final pocketsA = SupabasePocketRepository(a.client);
      final pocketsB = SupabasePocketRepository(b.client);
      await accountsA.createAccount('Banco', 'savings', 'COP', 1000);
      final account = await find(accountsA, 'Banco');
      final pocket = await pocketsA.createPocket(account.id, 'Mio', 10);

      expect(await pocketsB.getPockets(account.id), isEmpty);
      await expectLater(
        pocketsB.createPocket(account.id, 'Intruso', 0),
        throwsA(isA<NotFoundFailure>()),
      );
      await expectLater(
        pocketsB.deposit(account.id, pocket.id, 1),
        throwsA(isA<NotFoundFailure>()),
      );
      await expectLater(
        pocketsB.withdraw(account.id, pocket.id, 1),
        throwsA(isA<NotFoundFailure>()),
      );
      await expectLater(
        pocketsB.updatePocket(account.id, pocket.id, 'Hack'),
        throwsA(isA<NotFoundFailure>()),
      );
      await expectLater(
        pocketsB.deletePocket(account.id, pocket.id),
        throwsA(isA<NotFoundFailure>()),
      );
      expect((await pocketsA.getPockets(account.id)).single.name, 'Mio');
    });

    test(
      'anon cannot read accounts or call the RPCs (denied by grants)',
      () async {
        final anon = LiveHarness.anonClient();

        Future<Object?> failure(Future<dynamic> call) async {
          try {
            await call;
          } catch (e) {
            return mapPostgrestError(e);
          }
          return null;
        }

        expect(
          await failure(anon.from('finanzapp_accounts').select('id')),
          isA<ForbiddenFailure>(),
        );
        expect(
          await failure(
            anon.rpc<dynamic>(
              'fz_create_account',
              params: {'p_name': 'x', 'p_type': 'cash'},
            ),
          ),
          isA<ForbiddenFailure>(),
        );
        expect(
          await failure(
            anon.rpc<dynamic>(
              'fz_pocket_deposit',
              params: {
                'p_pocket_id': '00000000-0000-0000-0000-000000000000',
                'p_amount': 1,
              },
            ),
          ),
          isA<ForbiddenFailure>(),
        );
      },
    );
  }, skip: LiveHarness.skipReason);
}
