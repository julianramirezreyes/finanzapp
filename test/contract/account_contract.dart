import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/account_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds an [AccountRepository] wired to a controllable backend double.
///
/// One driver per implementation (Http today, Supabase from C2.b). The
/// contract only talks to the repository interface, so every implementation
/// is held to the same observable behavior.
abstract class AccountContractDriver {
  /// Human readable implementation name used in test titles.
  String get name;

  /// Non-null when this variant cannot run yet; the group is then reported as
  /// skipped with this reason instead of silently passing.
  String? get skipReason => null;

  /// A repository whose backend currently holds [accounts].
  AccountRepository withAccounts(List<Account> accounts);

  /// A repository whose backend rejects every call with a server error.
  AccountRepository failing();
}

/// A driver for an implementation that does not exist yet.
class PendingAccountDriver implements AccountContractDriver {
  const PendingAccountDriver(this.name);

  @override
  final String name;

  @override
  String get skipReason => '$name is not implemented yet (pending C2.b)';

  @override
  AccountRepository withAccounts(List<Account> accounts) =>
      throw UnimplementedError(skipReason);

  @override
  AccountRepository failing() => throw UnimplementedError(skipReason);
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
      final repo = driver.withAccounts([
        _account('acc-1', balance: 1500),
        _account('acc-2'),
      ]);

      final accounts = await repo.getAccounts();

      expect(accounts.map((a) => a.id), ['acc-1', 'acc-2']);
      expect(accounts.first.balance, 1500);
      expect(accounts.first.currency, 'COP');
    });

    test('getAccounts returns an empty list when there are none', () async {
      final repo = driver.withAccounts(const []);

      expect(await repo.getAccounts(), isEmpty);
    });

    test('reorderAccounts completes for a valid order', () async {
      final repo = driver.withAccounts([_account('acc-1'), _account('acc-2')]);

      await repo.reorderAccounts([_account('acc-2'), _account('acc-1')]);
    });

    test('getAccounts surfaces backend failures as exceptions', () async {
      final repo = driver.failing();

      expect(repo.getAccounts(), throwsException);
    });

    test('reorderAccounts surfaces backend failures as exceptions', () async {
      final repo = driver.failing();

      expect(repo.reorderAccounts([_account('acc-1')]), throwsException);
    });
  }, skip: driver.skipReason);
}
