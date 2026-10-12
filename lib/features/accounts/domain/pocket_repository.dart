import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';

/// Source-agnostic access to the pockets of an account.
abstract interface class PocketRepository {
  Future<List<Pocket>> getPockets(String accountId);

  Future<Pocket> createPocket(
    String accountId,
    String name,
    double initialBalance,
  );

  Future<Pocket> deposit(String accountId, String pocketId, double amount);

  Future<Pocket> withdraw(String accountId, String pocketId, double amount);

  Future<void> deletePocket(String accountId, String pocketId);

  Future<Pocket> updatePocket(String accountId, String pocketId, String name);
}
