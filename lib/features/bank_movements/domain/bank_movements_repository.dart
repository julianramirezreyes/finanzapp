import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';

/// A card of a bank (archived cards included so old movements keep a name).
class BankCardRef {
  const BankCardRef({
    required this.id,
    required this.accountId,
    required this.title,
    required this.isCredit,
    required this.archived,
  });

  final String id;
  final String accountId;
  final String title;
  final bool isCredit;
  final bool archived;
}

/// Read access to every movement associated with one bank.
abstract interface class BankMovementsRepository {
  /// Transactions recorded on [bankId] or received by it as destination.
  Future<List<Transaction>> getBankTransactions(String bankId);

  /// Transactions tied to any of [cardIds] (card purchases, card payments,
  /// advances), whichever account recorded them.
  Future<List<Transaction>> getCardTransactions(List<String> cardIds);

  /// Cards of [bankId], archived included.
  Future<List<BankCardRef>> getBankCards(String bankId);

  /// Every card of the user, to know which bank a paid card belongs to.
  Future<List<BankCardRef>> getAllCards();
}
