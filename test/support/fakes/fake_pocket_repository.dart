import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket_repository.dart';

/// In-memory [PocketRepository] for UI tests: transport independent.
class FakePocketRepository implements PocketRepository {
  FakePocketRepository({this.onGetPockets});

  /// Overrides [getPockets]; may throw to simulate a failing account.
  final Future<List<Pocket>> Function(String accountId)? onGetPockets;

  @override
  Future<List<Pocket>> getPockets(String accountId) async =>
      onGetPockets == null ? const [] : onGetPockets!(accountId);

  @override
  Future<Pocket> createPocket(
    String accountId,
    String name,
    double initialBalance,
  ) async => Pocket(
    id: 'fake-pocket',
    accountId: accountId,
    name: name,
    balance: initialBalance,
  );

  @override
  Future<Pocket> deposit(
    String accountId,
    String pocketId,
    double amount,
  ) async =>
      Pocket(id: pocketId, accountId: accountId, name: '', balance: amount);

  @override
  Future<Pocket> withdraw(
    String accountId,
    String pocketId,
    double amount,
  ) async => Pocket(id: pocketId, accountId: accountId, name: '', balance: 0);

  @override
  Future<void> deletePocket(String accountId, String pocketId) async {}

  @override
  Future<Pocket> updatePocket(
    String accountId,
    String pocketId,
    String name,
  ) async => Pocket(id: pocketId, accountId: accountId, name: name, balance: 0);
}
