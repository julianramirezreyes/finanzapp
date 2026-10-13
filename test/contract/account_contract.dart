import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/account_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds an [AccountRepository] wired to a controllable backend double.
///
/// One driver per implementation (Http and Supabase). The
/// contract only talks to the repository interface, so every implementation
/// is held to the same observable behavior.
abstract class AccountContractDriver {
  /// Human readable implementation name used in test titles.
  String get name;

  /// Non-null when this variant cannot run yet; the group is then reported as
  /// skipped with this reason instead of silently passing.
  String? get skipReason => null;

  /// A repository whose backend currently holds [accounts].
  Future<AccountRepository> withAccounts(List<Account> accounts);

  /// A repository whose backend rejects every call with a server error.
  Future<AccountRepository> failing();
}

Account _account(String id, {double balance = 0}) => Account(
  id: id,
  name: 'Cuenta $id',
  type: 'cash',
  balance: balance,
  currency: 'COP',
);

/// Behavior every [AccountRepository] implementation must satisfy.
void runAccountContract(AccountContractDriver driver) {
  group('${driver.name} satisfies the AccountRepository contract', () {
    test('getAccounts returns the stored accounts', () async {
      final repo = await driver.withAccounts([
        _account('acc-1', balance: 1500),
        _account('acc-2'),
      ]);

      final accounts = await repo.getAccounts();

      expect(accounts.map((a) => a.id), ['acc-1', 'acc-2']);
      expect(accounts.first.balance, 1500);
      expect(accounts.first.currency, 'COP');
    });

    test('getAccounts returns an empty list when there are none', () async {
      final repo = await driver.withAccounts(const []);

      expect(await repo.getAccounts(), isEmpty);
    });

    test('reorderAccounts completes for a valid order', () async {
      final repo = await driver.withAccounts([
        _account('acc-1'),
        _account('acc-2'),
      ]);

      await repo.reorderAccounts([_account('acc-2'), _account('acc-1')]);
    });

    test('createAccount and deleteAccount complete', () async {
      final repo = await driver.withAccounts([_account('acc-1')]);

      await repo.createAccount('Nueva', 'savings', 'COP', 1000);
      await repo.deleteAccount('acc-1');
    });

    test('getAccounts surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.getAccounts(), throwsException);
    });

    test('reorderAccounts surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.reorderAccounts([_account('acc-1')]), throwsException);
    });

    test('write operations surface backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.createAccount('x', 'cash', 'COP', 0), throwsException);
      expect(repo.deleteAccount('acc-1'), throwsException);
    });
  }, skip: driver.skipReason);
}
