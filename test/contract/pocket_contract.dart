import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a [PocketRepository] wired to a controllable backend double.
///
/// One driver per implementation (Http and Supabase). The contract only talks
/// to the repository interface, so every implementation is held to the same
/// observable behavior.
abstract class PocketContractDriver {
  /// Human readable implementation name used in test titles.
  String get name;

  /// Non-null when this variant cannot run yet; the group is then reported as
  /// skipped with this reason instead of silently passing.
  String? get skipReason => null;

  /// A repository whose backend currently holds [pockets].
  Future<PocketRepository> withPockets(List<Pocket> pockets);

  /// A repository whose backend answers every balance operation (create,
  /// deposit, withdraw, delete) with [pocket].
  Future<PocketRepository> afterBalanceChange(Pocket pocket);

  /// A repository whose backend answers a rename with [pocket].
  Future<PocketRepository> afterRename(Pocket pocket);

  /// A repository whose backend rejects every call with a server error.
  Future<PocketRepository> failing();
}

Pocket _pocket(String id, {String name = 'Viaje', double balance = 0}) =>
    Pocket(id: id, accountId: 'acc-1', name: name, balance: balance);

/// Behavior every [PocketRepository] implementation must satisfy.
void runPocketContract(PocketContractDriver driver) {
  group('${driver.name} satisfies the PocketRepository contract', () {
    test('getPockets returns the stored pockets', () async {
      final repo = await driver.withPockets([
        _pocket('p-1', name: 'Viaje', balance: 500),
        _pocket('p-2', name: 'Casa', balance: 1250.5),
      ]);

      final pockets = await repo.getPockets('acc-1');

      expect(pockets.map((p) => p.id), ['p-1', 'p-2']);
      expect(pockets.last.name, 'Casa');
      expect(pockets.last.balance, 1250.5);
      expect(pockets.first.accountId, 'acc-1');
    });

    test('getPockets returns an empty list when there are none', () async {
      final repo = await driver.withPockets(const []);

      expect(await repo.getPockets('acc-1'), isEmpty);
    });

    test('createPocket returns the created pocket', () async {
      final repo = await driver.afterBalanceChange(
        _pocket('p-new', name: 'Nuevo', balance: 100),
      );

      final pocket = await repo.createPocket('acc-1', 'Nuevo', 100);

      expect(pocket.id, 'p-new');
      expect(pocket.name, 'Nuevo');
      expect(pocket.balance, 100);
    });

    test('deposit and withdraw return the updated pocket', () async {
      final repo = await driver.afterBalanceChange(
        _pocket('p-1', balance: 700),
      );

      expect((await repo.deposit('acc-1', 'p-1', 200)).balance, 700);
      expect((await repo.withdraw('acc-1', 'p-1', 200)).balance, 700);
    });

    test('deletePocket completes', () async {
      final repo = await driver.afterBalanceChange(_pocket('p-1'));

      await repo.deletePocket('acc-1', 'p-1');
    });

    test('updatePocket returns the renamed pocket', () async {
      final repo = await driver.afterRename(_pocket('p-1', name: 'Casa'));

      final pocket = await repo.updatePocket('acc-1', 'p-1', 'Casa');

      expect(pocket.id, 'p-1');
      expect(pocket.name, 'Casa');
    });

    test('every operation surfaces backend failures as exceptions', () async {
      final repo = await driver.failing();

      expect(repo.getPockets('acc-1'), throwsException);
      expect(repo.createPocket('acc-1', 'x', 0), throwsException);
      expect(repo.deposit('acc-1', 'p-1', 1), throwsException);
      expect(repo.withdraw('acc-1', 'p-1', 1), throwsException);
      expect(repo.deletePocket('acc-1', 'p-1'), throwsException);
      expect(repo.updatePocket('acc-1', 'p-1', 'x'), throwsException);
    });
  }, skip: driver.skipReason);
}
