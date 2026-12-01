import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/transactions/data/transaction_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/presentation/pay_debt_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes/fake_transaction_repository.dart';

Account _account(String id, String name, {String type = 'cash'}) =>
    Account(id: id, name: name, type: type, balance: 500000, currency: 'COP');

void main() {
  testWidgets(
    'PayDebtDialog pays the row card via vault_card_id from the picked source '
    'account',
    (tester) async {
      final txRepo = FakeTransactionRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            transactionRepositoryProvider.overrideWithValue(txRepo),
            accountsListProvider.overrideWith(
              (ref) async => [
                _account('acc-cash', 'Efectivo'),
                _account('acc-credit', 'TarjetaCredito', type: 'credit'),
              ],
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: PayDebtDialog(
                vaultCardId: 'vault-card-77',
                cardTitle: 'Oro Card',
                cardDebt: 95000,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Pick the source (cash) account — credit accounts must be excluded.
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      // The credit account must NOT appear as a selectable source.
      expect(find.textContaining('TarjetaCredito'), findsNothing);
      await tester.tap(find.textContaining('Efectivo').last);
      await tester.pumpAndSettle();

      // Enter the amount.
      await tester.enterText(find.byType(TextField).first, '45000');
      await tester.pumpAndSettle();

      // Confirm.
      await tester.tap(find.widgetWithText(ElevatedButton, 'Pagar'));
      await tester.pumpAndSettle();

      expect(txRepo.payments, hasLength(1));
      final payment = txRepo.payments.single;
      expect(payment.vaultCardId, 'vault-card-77');
      expect(payment.accountId, 'acc-cash');
      expect(payment.amount, 45000);
    },
  );

  Future<FakeTransactionRepository> pumpDialog(
    WidgetTester tester, {
    Object? error,
  }) async {
    final txRepo = FakeTransactionRepository(error: error);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          transactionRepositoryProvider.overrideWithValue(txRepo),
          accountsListProvider.overrideWith(
            (ref) async => [_account('acc-cash', 'Efectivo')],
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: PayDebtDialog(
              vaultCardId: 'vault-card-77',
              cardTitle: 'Oro Card',
              cardDebt: 95000,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Efectivo').last);
    await tester.pumpAndSettle();
    return txRepo;
  }

  testWidgets('blank description goes through the use case default', (
    tester,
  ) async {
    final txRepo = await pumpDialog(tester);
    await tester.enterText(find.byType(TextField).first, '45000');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Pagar'));
    await tester.pumpAndSettle();

    expect(txRepo.payments.single.description, 'Pago Tarjeta de Crédito');
  });

  testWidgets('amount over the use case maximum is blocked with a message', (
    tester,
  ) async {
    final txRepo = await pumpDialog(tester);
    await tester.enterText(find.byType(TextField).first, '10000001');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Pagar'));
    await tester.pumpAndSettle();

    expect(txRepo.payments, isEmpty);
    expect(
      find.text('El monto excede el máximo permitido para un pago'),
      findsOneWidget,
    );
  });

  testWidgets(
    'repository failure keeps the dialog open and shows the message',
    (tester) async {
      final txRepo = await pumpDialog(
        tester,
        error: const ForbiddenFailure('La cuenta o la tarjeta no pertenece'),
      );
      await tester.enterText(find.byType(TextField).first, '45000');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Pagar'));
      await tester.pumpAndSettle();

      expect(txRepo.payments, isEmpty);
      expect(find.byType(PayDebtDialog), findsOneWidget);
      expect(
        find.textContaining('La cuenta o la tarjeta no pertenece'),
        findsOneWidget,
      );
    },
  );
}
