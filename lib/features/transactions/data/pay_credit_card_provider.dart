import 'package:finanzapp_v2/core/invalidation/data_invalidator.dart';
import 'package:finanzapp_v2/features/transactions/data/transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/domain/pay_credit_card_use_case.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final payCreditCardUseCaseProvider = Provider<PayCreditCardUseCase>(
  (ref) => PayCreditCardUseCase(ref.watch(transactionRepositoryProvider)),
);

/// Everything a card payment moves: the movement lists (transactions, history,
/// budgets, snapshots), the cash balances and the card debt rollups. Both entry
/// points (vault dialog and transaction form) refresh this one scope.
const Set<DataMutation> kCardPaymentScope = {
  DataMutation.txEffects,
  DataMutation.balanceEffects,
  DataMutation.debtEffects,
};

/// Call after [PayCreditCardUseCase] reports success.
void invalidateAfterCardPayment(WidgetRef ref) =>
    invalidateAfterMutation(ref, scope: kCardPaymentScope);
