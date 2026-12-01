import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/transactions/domain/pay_credit_card_use_case.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes/fake_transaction_repository.dart';

Account _account(String id, {String type = 'cash'}) =>
    Account(id: id, name: id, type: type, balance: 1000, currency: 'COP');

void main() {
  final date = DateTime.utc(2026, 11, 20, 10);

  group('PayCreditCardUseCase', () {
    test(
      'delegates a valid payment to the repository with the given date',
      () async {
        final repo = FakeTransactionRepository();
        final useCase = PayCreditCardUseCase(repo);

        final result = await useCase(
          vaultCardId: 'card-1',
          amount: 45000,
          sourceAccount: _account('cash-1'),
          date: date,
          description: 'Abono',
        );

        expect(result, isA<PayCreditCardSuccess>());
        expect(repo.payments, hasLength(1));
        final p = repo.payments.single;
        expect(p.vaultCardId, 'card-1');
        expect(p.accountId, 'cash-1');
        expect(p.amount, 45000);
        expect(p.date, date);
        expect(p.description, 'Abono');
      },
    );

    test('blank or missing description uses the documented default', () async {
      final repo = FakeTransactionRepository();
      final useCase = PayCreditCardUseCase(repo);

      await useCase(
        vaultCardId: 'card-1',
        amount: 1000,
        sourceAccount: _account('cash-1'),
        date: date,
        description: '   ',
      );
      await useCase(
        vaultCardId: 'card-1',
        amount: 1000,
        sourceAccount: _account('cash-1'),
        date: date,
      );

      expect(
        repo.payments.map((p) => p.description),
        everyElement(PayCreditCardUseCase.defaultDescription),
      );
      expect(
        PayCreditCardUseCase.defaultDescription,
        'Pago Tarjeta de Crédito',
      );
    });

    test('trims the description', () async {
      final repo = FakeTransactionRepository();
      await PayCreditCardUseCase(repo)(
        vaultCardId: 'card-1',
        amount: 1000,
        sourceAccount: _account('cash-1'),
        date: date,
        description: '  Abono  ',
      );
      expect(repo.payments.single.description, 'Abono');
    });

    final invalid =
        <
          String,
          ({
            String? card,
            double amount,
            Account? source,
            PayCreditCardFailureReason reason,
          })
        >{
          'no card': (
            card: null,
            amount: 1000,
            source: _account('cash-1'),
            reason: PayCreditCardFailureReason.noCard,
          ),
          'empty card id': (
            card: '',
            amount: 1000,
            source: _account('cash-1'),
            reason: PayCreditCardFailureReason.noCard,
          ),
          'zero amount': (
            card: 'c',
            amount: 0,
            source: _account('cash-1'),
            reason: PayCreditCardFailureReason.invalidAmount,
          ),
          'negative amount': (
            card: 'c',
            amount: -5,
            source: _account('cash-1'),
            reason: PayCreditCardFailureReason.invalidAmount,
          ),
          'NaN amount': (
            card: 'c',
            amount: double.nan,
            source: _account('cash-1'),
            reason: PayCreditCardFailureReason.invalidAmount,
          ),
          'amount over the maximum': (
            card: 'c',
            amount: 10000000.01,
            source: _account('cash-1'),
            reason: PayCreditCardFailureReason.amountTooLarge,
          ),
          'no source account': (
            card: 'c',
            amount: 1000,
            source: null,
            reason: PayCreditCardFailureReason.noSourceAccount,
          ),
          'credit source account': (
            card: 'c',
            amount: 1000,
            source: _account('cc', type: 'credit'),
            reason: PayCreditCardFailureReason.creditSourceAccount,
          ),
        };

    invalid.forEach((name, c) {
      test('rejects $name without touching the repository', () async {
        final repo = FakeTransactionRepository();
        final result = await PayCreditCardUseCase(repo)(
          vaultCardId: c.card,
          amount: c.amount,
          sourceAccount: c.source,
          date: date,
        );
        expect(result, isA<PayCreditCardFailure>());
        expect((result as PayCreditCardFailure).reason, c.reason);
        expect(result.message, isNotEmpty);
        expect(repo.payments, isEmpty);
      });
    });

    test('accepts exactly the maximum amount', () async {
      final repo = FakeTransactionRepository();
      final result = await PayCreditCardUseCase(repo)(
        vaultCardId: 'c',
        amount: PayCreditCardUseCase.maxAmount,
        sourceAccount: _account('cash-1'),
        date: date,
      );
      expect(result, isA<PayCreditCardSuccess>());
    });

    test(
      'maps repository failures to a typed failure with the message',
      () async {
        final repo = FakeTransactionRepository(
          error: const ForbiddenFailure('La cuenta o la tarjeta no pertenece'),
        );
        final result = await PayCreditCardUseCase(repo)(
          vaultCardId: 'c',
          amount: 1000,
          sourceAccount: _account('cash-1'),
          date: date,
        );
        expect(result, isA<PayCreditCardFailure>());
        final failure = result as PayCreditCardFailure;
        expect(failure.reason, PayCreditCardFailureReason.rejected);
        expect(failure.message, 'La cuenta o la tarjeta no pertenece');
      },
    );

    test('payableSourceAccounts drops credit accounts', () {
      final list = payableSourceAccounts([
        _account('a'),
        _account('cc', type: 'credit'),
        _account('b', type: 'savings'),
      ]);
      expect(list.map((a) => a.id), ['a', 'b']);
    });
  });
}
