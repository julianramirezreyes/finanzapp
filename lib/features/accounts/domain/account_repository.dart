import 'package:finanzapp_v2/features/accounts/domain/account.dart';

/// Source-agnostic access to the user's accounts.
abstract interface class AccountRepository {
  Future<List<Account>> getAccounts();

  Future<void> createAccount(
    String name,
    String type,
    String currency,
    double initialBalance, {
    bool includeInNetWorth = true,
  });

  Future<void> updateAccount(Account account);

  Future<void> reorderAccounts(List<Account> accounts);

  Future<void> deleteAccount(String accountId);

  Future<Map<String, dynamic>> getDebtSummary(String accountId);

  Future<Map<String, dynamic>> getAccountWithPockets(String accountId);
}
