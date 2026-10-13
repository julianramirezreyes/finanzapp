import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/postgrest_failure_mapper.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/supabase_vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/assets/data/supabase_asset_repository.dart';
import 'package:finanzapp_v2/features/transactions/data/supabase_transaction_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/live_harness.dart';

/// Live checks of the vault + assets slice against the LOCAL stack.
///
/// Needs `supabase start` + migrations applied (`supabase db reset`) and
/// `--dart-define-from-file=env/local.json`. Every fixture is created through
/// the repositories themselves (no privileged SQL). Never part of default
/// `flutter test`.
void main() {
  const cardData = '{"card_type":"credit","cutoff_days":[15,30]}';

  Future<Account> newAccount(
    SupabaseAccountRepository accounts,
    String name, {
    double balance = 1000000,
  }) async {
    await accounts.createAccount(name, 'cash', 'COP', balance);
    return (await accounts.getAccounts()).singleWhere((a) => a.name == name);
  }

  Future<VaultItem> newCard(
    SupabaseVaultRepository vault,
    String accountId, {
    String title = 'Visa',
  }) async {
    await vault.createVaultItem(accountId, title, cardData, true);
    return (await vault.getVaultItems(
      accountId,
    )).singleWhere((i) => i.title == title);
  }

  Future<void> purchase(
    SupabaseTransactionRepository txs,
    String accountId,
    String cardId,
    double amount,
  ) => txs.createTransaction(
    accountId: accountId,
    amount: amount,
    type: 'expense',
    category: 'Compras',
    description: 'compra',
    date: DateTime.now().toUtc(),
    context: 'personal',
    paidWithCreditCard: true,
    vaultCardId: cardId,
    installments: 12,
  );

  Future<Object?> failure(Future<dynamic> call) async {
    try {
      await call;
    } catch (e) {
      return e is DataFailure ? e : mapPostgrestError(e);
    }
    return null;
  }

  group('Supabase vault against the local stack', () {
    test('create, list and update keep data as a JSON string', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final vault = SupabaseVaultRepository(a.client);
      final acc = await newAccount(accounts, 'Caja');

      await vault.createVaultItem(
        acc.id,
        'Netflix',
        '{"username":"julian","password":"s3cret"}',
        false,
      );
      final card = await newCard(vault, acc.id);

      var items = await vault.getVaultItems(acc.id);
      expect(items, hasLength(2));
      expect(items.first.title, 'Visa', reason: 'newest first');
      expect(card.data, isA<String>());
      expect(card.isCard, isTrue);
      expect(card.cardType, 'credit');
      expect(card.cutoffDays, [15, 30]);
      final secure = items.singleWhere((i) => i.title == 'Netflix');
      expect(secure.isCard, isFalse);
      expect(secure.parsedData['username'], 'julian');

      await vault.updateVaultItem(
        acc.id,
        card.id,
        'Visa Gold',
        '{"card_type":"credit","cutoff_days":[10]}',
        true,
      );

      items = await vault.getVaultItems(acc.id);
      final updated = items.singleWhere((i) => i.id == card.id);
      expect(updated.title, 'Visa Gold');
      expect(updated.cutoffDays, [10]);
      expect(updated.accountId, acc.id);
    });

    test('invalid data is a ValidationFailure; nothing is created', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final vault = SupabaseVaultRepository(a.client);
      final acc = await newAccount(accounts, 'Caja');

      expect(
        await failure(vault.createVaultItem(acc.id, 'x', 'not json', false)),
        isA<ValidationFailure>(),
      );
      expect(await vault.getVaultItems(acc.id), isEmpty);
    });

    test(
      'two users: no read, no write, no leak of the foreign vault',
      () async {
        final (a, b) = await LiveHarness.twoUsers();
        final accountsA = SupabaseAccountRepository(a.client);
        final accountsB = SupabaseAccountRepository(b.client);
        final vaultA = SupabaseVaultRepository(a.client);
        final vaultB = SupabaseVaultRepository(b.client);
        final accA = await newAccount(accountsA, 'A caja');
        final accB = await newAccount(accountsB, 'B caja');
        final cardA = await newCard(vaultA, accA.id);

        // Accepted delta: the foreign vault reads as empty, not as 403.
        expect(await vaultB.getVaultItems(accA.id), isEmpty);
        expect(await vaultB.getVaultDebtSummary(accB.id), isEmpty);
        expect(
          await failure(vaultB.getVaultDebtSummary(accA.id)),
          isA<ForbiddenFailure>(),
        );
        expect(
          await failure(vaultB.createVaultItem(accA.id, 'x', '{}', false)),
          isA<ForbiddenFailure>(),
        );
        for (final call in <Future<dynamic> Function()>[
          () => vaultB.updateVaultItem(accA.id, cardA.id, 'hack', '{}', false),
          () => vaultB.deleteVaultItem(accA.id, cardA.id),
          () => vaultB.archiveCard(accA.id, cardA.id),
          () => vaultB.settleCardDebt(accA.id, cardA.id),
        ]) {
          expect(await failure(call()), isA<ForbiddenFailure>());
        }
        final intact = (await vaultA.getVaultItems(accA.id)).single;
        expect(intact.title, 'Visa');
      },
    );

    test('delete without movements removes the card', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final vault = SupabaseVaultRepository(a.client);
      final acc = await newAccount(accounts, 'Caja');
      final card = await newCard(vault, acc.id);

      await vault.deleteVaultItem(acc.id, card.id);

      expect(await vault.getVaultItems(acc.id), isEmpty);
      expect(
        await failure(vault.deleteVaultItem(acc.id, card.id)),
        isA<ForbiddenFailure>(),
      );
    });

    test(
      'delete with movements -> HasMovementsFailure; settle, archive',
      () async {
        final a = await LiveHarness.signUp();
        final accounts = SupabaseAccountRepository(a.client);
        final vault = SupabaseVaultRepository(a.client);
        final txs = SupabaseTransactionRepository(a.client);
        final acc = await newAccount(accounts, 'Fuente');
        final card = await newCard(vault, acc.id);
        await purchase(txs, acc.id, card.id, 500000);

        final deleteFailure = await failure(
          vault.deleteVaultItem(acc.id, card.id),
        );
        expect(deleteFailure, isA<HasMovementsFailure>());
        expect(await vault.getVaultItems(acc.id), hasLength(1));

        // The offer the vault screen makes: settle without moving cash...
        final balanceBefore = (await accounts.getAccounts()).single.balance;
        expect(await vault.settleCardDebt(acc.id, card.id), 500000);
        expect((await accounts.getAccounts()).single.balance, balanceBefore);
        expect(
          (await vault.getVaultDebtSummary(acc.id)).single['total_debt'],
          0,
        );

        // ...then archive: the card disappears, its movements stay.
        await vault.archiveCard(acc.id, card.id);
        expect(await vault.getVaultItems(acc.id), isEmpty);
        expect(await vault.getVaultDebtSummary(acc.id), isEmpty);
        final movements = await txs.getTransactions();
        expect(movements.where((t) => t.vaultCardId == card.id), hasLength(2));
      },
    );

    test(
      'archived cards cannot be updated, deleted, settled or archived',
      () async {
        final a = await LiveHarness.signUp();
        final accounts = SupabaseAccountRepository(a.client);
        final vault = SupabaseVaultRepository(a.client);
        final acc = await newAccount(accounts, 'Caja');
        final card = await newCard(vault, acc.id);
        await vault.archiveCard(acc.id, card.id);

        for (final call in <Future<dynamic> Function()>[
          () => vault.updateVaultItem(acc.id, card.id, 'x', '{}', true),
          () => vault.deleteVaultItem(acc.id, card.id),
          () => vault.settleCardDebt(acc.id, card.id),
          () => vault.archiveCard(acc.id, card.id),
        ]) {
          expect(await failure(call()), isA<ForbiddenFailure>());
        }
      },
    );

    test('settling twice is idempotent: 300000 then 0', () async {
      final a = await LiveHarness.signUp();
      final accounts = SupabaseAccountRepository(a.client);
      final vault = SupabaseVaultRepository(a.client);
      final txs = SupabaseTransactionRepository(a.client);
      final acc = await newAccount(accounts, 'Fuente');
      final card = await newCard(vault, acc.id);
      await purchase(txs, acc.id, card.id, 500000);
      await txs.payCreditCard(
        vaultCardId: card.id,
        amount: 200000,
        accountId: acc.id,
        date: DateTime.now().toUtc(),
      );

      expect(await vault.settleCardDebt(acc.id, card.id), 300000);
      expect(await vault.settleCardDebt(acc.id, card.id), 0);
      final forgiveness = (await txs.getTransactions()).where(
        (t) => t.description == 'Saldo de deuda (perdón)',
      );
      expect(forgiveness, hasLength(1));
    });

    test(
      'debt summary matches the transaction rpcs: 500k - 200k = 300k',
      () async {
        final a = await LiveHarness.signUp();
        final accounts = SupabaseAccountRepository(a.client);
        final vault = SupabaseVaultRepository(a.client);
        final txs = SupabaseTransactionRepository(a.client);
        final acc = await newAccount(accounts, 'Fuente');
        expect(await vault.getVaultDebtSummary(acc.id), isEmpty);
        final card = await newCard(vault, acc.id);
        // A debit card must not appear in the credit debt summary.
        await vault.createVaultItem(
          acc.id,
          'Debito',
          '{"card_type":"debit"}',
          true,
        );

        var summary = await vault.getVaultDebtSummary(acc.id);
        expect(summary, hasLength(1));
        expect(summary.single['total_debt'], 0);

        await purchase(txs, acc.id, card.id, 500000);
        summary = await vault.getVaultDebtSummary(acc.id);
        expect(summary.single['vault_card_id'], card.id);
        expect(summary.single['card_title'], 'Visa');
        expect(summary.single['total_debt'], 500000);
        expect(summary.single['month_debt'], 500000);
        expect(summary.single['cutoff_days'], [15, 30]);
        expect(summary.single['installments'], 1);
        expect(summary.single['days_until_cutoff'], isA<int>());

        await txs.payCreditCard(
          vaultCardId: card.id,
          amount: 200000,
          accountId: acc.id,
          date: DateTime.now().toUtc(),
        );

        summary = await vault.getVaultDebtSummary(acc.id);
        expect(summary.single['total_debt'], 300000);
        expect(summary.single['month_debt'], 300000);
        expect((await accounts.getAccounts()).single.balance, 800000);
      },
    );

    test('anon cannot read the vault table or call the vault rpcs', () async {
      final anon = LiveHarness.anonClient();

      expect(
        await failure(anon.from('finanzapp_account_vault').select('id')),
        isA<ForbiddenFailure>(),
      );
      for (final (name, params) in [
        (
          'fz_create_vault_item',
          {
            'p_account_id': _zero,
            'p_title': 'x',
            'p_data': '{}',
            'p_is_card': false,
          },
        ),
        ('fz_delete_vault_item', {'p_item_id': _zero}),
        ('fz_settle_vault_card', {'p_item_id': _zero}),
        ('fz_vault_debt_summary', {'p_account_id': _zero}),
      ]) {
        expect(
          await failure(anon.rpc<dynamic>(name, params: params)),
          isA<ForbiddenFailure>(),
          reason: name,
        );
      }
    });
  }, skip: LiveHarness.skipReason);

  group('Supabase assets against the local stack', () {
    test('create, list newest first, update and delete', () async {
      final a = await LiveHarness.signUp();
      final assets = SupabaseAssetRepository(a.client);

      await assets.createAsset('Carro', 45000000.5, 'vehicle', true);
      await assets.createAsset('Lote', 1200, 'real_estate', false);

      var list = await assets.getAssets();
      expect(list.map((x) => x.name), ['Lote', 'Carro']);
      expect(list.last.value, 45000000.5);
      expect(list.last.userId, a.id);
      expect(list.first.isTaxable, isFalse);

      final car = list.last;
      await assets.updateAsset(
        car.id,
        'Carro nuevo',
        30000000,
        'vehicle',
        false,
      );
      list = await assets.getAssets();
      final updated = list.singleWhere((x) => x.id == car.id);
      expect(updated.name, 'Carro nuevo');
      expect(updated.value, 30000000);
      expect(updated.isTaxable, isFalse);

      await assets.deleteAsset(car.id);
      expect((await assets.getAssets()).map((x) => x.name), ['Lote']);
    });

    test('negative and oversized values are refused', () async {
      final a = await LiveHarness.signUp();
      final assets = SupabaseAssetRepository(a.client);

      expect(
        await failure(assets.createAsset('x', -1, 'other', false)),
        isA<ValidationFailure>(),
      );
      expect(
        await failure(assets.createAsset('x', 1e14, 'other', false)),
        isA<ValidationFailure>(),
      );
      expect(await assets.getAssets(), isEmpty);
    });

    test(
      'two users: foreign assets are invisible and untouched (silent no-op)',
      () async {
        final (a, b) = await LiveHarness.twoUsers();
        final assetsA = SupabaseAssetRepository(a.client);
        final assetsB = SupabaseAssetRepository(b.client);
        await assetsA.createAsset('Privado', 100, 'other', true);
        final mine = (await assetsA.getAssets()).single;

        expect(await assetsB.getAssets(), isEmpty);
        await assetsB.updateAsset(mine.id, 'hack', 1, 'other', false);
        await assetsB.deleteAsset(mine.id);
        await assetsB.updateAsset(_zero, 'ghost', 1, 'other', false);
        await assetsB.deleteAsset(_zero);

        final intact = (await assetsA.getAssets()).single;
        expect(intact.name, 'Privado');
        expect(intact.value, 100);
      },
    );

    test('anon cannot read the assets table or call the asset rpcs', () async {
      final anon = LiveHarness.anonClient();

      expect(
        await failure(anon.from('finanzapp_assets').select('id')),
        isA<ForbiddenFailure>(),
      );
      expect(
        await failure(
          anon.rpc<dynamic>(
            'fz_create_asset',
            params: {'p_name': 'x', 'p_value': 1, 'p_type': 'other'},
          ),
        ),
        isA<ForbiddenFailure>(),
      );
      expect(
        await failure(
          anon.rpc<dynamic>('fz_delete_asset', params: {'p_id': _zero}),
        ),
        isA<ForbiddenFailure>(),
      );
    });
  }, skip: LiveHarness.skipReason);
}

const _zero = '00000000-0000-0000-0000-000000000000';
