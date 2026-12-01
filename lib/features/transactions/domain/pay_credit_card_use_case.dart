import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction_repository.dart';

/// Why a card payment was not recorded.
enum PayCreditCardFailureReason {
  noCard,
  invalidAmount,
  amountTooLarge,
  noSourceAccount,
  creditSourceAccount,

  /// The server (or transport) refused the payment.
  rejected,
}

sealed class PayCreditCardResult {
  const PayCreditCardResult();
}

final class PayCreditCardSuccess extends PayCreditCardResult {
  const PayCreditCardSuccess();
}

final class PayCreditCardFailure extends PayCreditCardResult {
  const PayCreditCardFailure(this.reason, this.message);

  final PayCreditCardFailureReason reason;

  /// User-facing message (Spanish).
  final String message;
}

/// Accounts that can fund a card payment: a credit account cannot pay a card.
List<Account> payableSourceAccounts(Iterable<Account> accounts) =>
    accounts.where((a) => a.type != 'credit').toList();

/// The ONE way to pay down a vault credit card.
///
/// Owns the validation (card chosen, `0 < amount <= [maxAmount]`, source is
/// not a credit account), the default description and the call to
/// [TransactionRepository.payCreditCard]. The vault "Pagar Tarjeta" dialog and
/// the transaction form toggle both delegate here, so the two entry points can
/// never diverge.
///
/// Debt rule (server side, `fz_vault_debt_summary`): a payment is an expense
/// with category exactly `Pago Tarjeta`, `paid_with_credit_card = false` and
/// `vault_card_id` = the card. Only `fz_pay_credit_card` writes such a row.
class PayCreditCardUseCase {
  const PayCreditCardUseCase(this._repository);

  final TransactionRepository _repository;

  /// Same ceiling as `fz_pay_credit_card`.
  static const double maxAmount = 10000000;

  /// Used when the user leaves the description blank.
  static const String defaultDescription = 'Pago Tarjeta de Crédito';

  Future<PayCreditCardResult> call({
    required String? vaultCardId,
    required double amount,
    required Account? sourceAccount,
    required DateTime date,
    String? description,
  }) async {
    if (vaultCardId == null || vaultCardId.isEmpty) {
      return const PayCreditCardFailure(
        PayCreditCardFailureReason.noCard,
        'Selecciona la tarjeta que vas a pagar',
      );
    }
    if (amount.isNaN || amount <= 0) {
      return const PayCreditCardFailure(
        PayCreditCardFailureReason.invalidAmount,
        'Ingrese un monto válido',
      );
    }
    if (amount > maxAmount) {
      return const PayCreditCardFailure(
        PayCreditCardFailureReason.amountTooLarge,
        'El monto excede el máximo permitido para un pago',
      );
    }
    if (sourceAccount == null) {
      return const PayCreditCardFailure(
        PayCreditCardFailureReason.noSourceAccount,
        'Selecciona la cuenta desde la cual harás el pago',
      );
    }
    if (sourceAccount.type == 'credit') {
      return const PayCreditCardFailure(
        PayCreditCardFailureReason.creditSourceAccount,
        'No se puede pagar una tarjeta desde otra cuenta de crédito',
      );
    }

    final trimmed = description?.trim() ?? '';
    try {
      await _repository.payCreditCard(
        vaultCardId: vaultCardId,
        amount: amount,
        accountId: sourceAccount.id,
        date: date,
        description: trimmed.isEmpty ? defaultDescription : trimmed,
      );
      return const PayCreditCardSuccess();
    } on DataFailure catch (e) {
      return PayCreditCardFailure(
        PayCreditCardFailureReason.rejected,
        e.message,
      );
    } catch (e) {
      return PayCreditCardFailure(
        PayCreditCardFailureReason.rejected,
        e.toString(),
      );
    }
  }
}
