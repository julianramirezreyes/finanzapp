import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction_repository.dart';

/// In-memory [TransactionRepository] for UI tests: transport independent.
///
/// Records the calls that matter to widget tests so they can assert intent
/// (what the UI asked for) instead of HTTP paths.
class FakeTransactionRepository implements TransactionRepository {
  FakeTransactionRepository({
    List<Transaction> transactions = const [],
    this.error,
  }) : transactions = List<Transaction>.of(transactions);

  final List<Transaction> transactions;

  /// When set, every mutation throws it.
  final Object? error;

  final List<Map<String, Object?>> created = [];
  final List<String> deleted = [];
  final List<Transaction> updated = [];
  final List<
    ({
      String vaultCardId,
      double amount,
      String accountId,
      DateTime date,
      String? description,
    })
  >
  payments = [];

  @override
  Future<List<Transaction>> getTransactions({
    DateTime? startDate,
    DateTime? endDate,
    String? budgetId,
    int limit = 50,
  }) async => List<Transaction>.of(transactions);

  @override
  Future<List<Transaction>> getHouseholdTransactions(
    String householdId,
  ) async => List<Transaction>.of(transactions);

  @override
  Future<void> createTransaction({
    required String accountId,
    required double amount,
    required String type,
    required String category,
    required String description,
    required DateTime date,
    required String context,
    String? householdId,
    String? budgetId,
    String? destinationAccountId,
    String? pocketId,
    bool excludeFromBalance = false,
    bool paidWithCreditCard = false,
    String? creditCardAccountId,
    String? vaultCardId,
    int installments = 1,
  }) async {
    if (error != null) throw error!;
    created.add({
      'accountId': accountId,
      'amount': amount,
      'type': type,
      'category': category,
      'description': description,
      'date': date,
      'context': context,
      'householdId': householdId,
      'budgetId': budgetId,
      'destinationAccountId': destinationAccountId,
      'pocketId': pocketId,
      'excludeFromBalance': excludeFromBalance,
      'paidWithCreditCard': paidWithCreditCard,
      'creditCardAccountId': creditCardAccountId,
      'vaultCardId': vaultCardId,
      'installments': installments,
    });
  }

  @override
  Future<void> updateTransaction(Transaction transaction) async {
    if (error != null) throw error!;
    updated.add(transaction);
  }

  @override
  Future<void> deleteTransaction(String id) async {
    if (error != null) throw error!;
    deleted.add(id);
  }

  @override
  Future<void> payCreditCard({
    required String vaultCardId,
    required double amount,
    required String accountId,
    required DateTime date,
    String? description,
  }) async {
    if (error != null) throw error!;
    payments.add((
      vaultCardId: vaultCardId,
      amount: amount,
      accountId: accountId,
      date: date,
      description: description,
    ));
  }
}
