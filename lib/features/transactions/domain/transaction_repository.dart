import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';

/// Source-agnostic access to personal and household transactions.
abstract interface class TransactionRepository {
  // Personal transactions
  Future<List<Transaction>> getTransactions({
    DateTime? startDate,
    DateTime? endDate,
    String? budgetId,
    int limit = 50,
  });

  // Household transactions
  Future<List<Transaction>> getHouseholdTransactions(String householdId);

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
  });

  Future<void> updateTransaction(Transaction transaction);

  Future<void> deleteTransaction(String id);

  /// Records a payment (expense from the source account) that reduces the
  /// target card's derived debt. The payment is keyed to the card via
  /// [vaultCardId]; a request without it is rejected by the server.
  Future<void> payCreditCard({
    required String vaultCardId,
    required double amount,
    required String accountId,
    required DateTime date,
    String? description,
  });
}
