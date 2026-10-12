import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/account_repository.dart';

/// In-memory [AccountRepository] for UI tests: transport independent.
class FakeAccountRepository implements AccountRepository {
  FakeAccountRepository({
    List<Account> accounts = const [],
    this.reorderError,
    this.debtSummary = const {},
  }) : accounts = List<Account>.of(accounts);

  final List<Account> accounts;

  /// When set, [reorderAccounts] throws it instead of recording the call.
  final Object? reorderError;
  final Map<String, dynamic> debtSummary;

  /// Every list passed to [reorderAccounts] (in call order).
  final List<List<Account>> reorderCalls = [];

  @override
  Future<List<Account>> getAccounts() async => List<Account>.of(accounts);

  @override
  Future<void> createAccount(
    String name,
    String type,
    String currency,
    double initialBalance, {
    bool includeInNetWorth = true,
  }) async {}

  @override
  Future<void> updateAccount(Account account) async {}

  @override
  Future<void> reorderAccounts(List<Account> accounts) async {
    reorderCalls.add(List<Account>.of(accounts));
    final error = reorderError;
    if (error != null) throw error;
  }

  @override
  Future<void> deleteAccount(String accountId) async {}

  @override
  Future<Map<String, dynamic>> getDebtSummary(String accountId) async =>
      debtSummary;

  @override
  Future<Map<String, dynamic>> getAccountWithPockets(String accountId) async =>
      {};
}
