import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/automation/data/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';
import 'package:finanzapp_v2/features/automation/presentation/recurring_payments_screen.dart';
import 'package:finanzapp_v2/features/budgets/data/budgets_provider.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/household/data/household_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes/fake_automation_repository.dart';

Budget _budget(String id, String name, {required bool fixed}) => Budget(
  id: id,
  userId: 'user-1',
  category: name,
  limitAmount: 100000,
  period: 'monthly',
  isRecurrent: fixed,
);

void main() {
  testWidgets(
    'nuevo pago lists fixed expenses and goals for the chosen context',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            automationRepositoryProvider.overrideWithValue(
              FakeAutomationRepository(),
            ),
            allRecurringPaymentsProvider.overrideWith(
              (ref) async => <RecurringPayment>[],
            ),
            accountsListProvider.overrideWith(
              (ref) async => [
                Account(
                  id: 'acc-1',
                  name: 'Billetera',
                  type: 'cash',
                  balance: 0,
                  currency: 'COP',
                ),
              ],
            ),
            creditCardsWithDebtProvider.overrideWith(
              (ref) async => <Map<String, dynamic>>[],
            ),
            householdProvider.overrideWith((ref) async => null),
            budgetsListProvider(null).overrideWith(
              (ref) async => [
                _budget('fixed-1', 'Arriendo', fixed: true),
                _budget('goal-1', 'Xbox', fixed: false),
              ],
            ),
          ],
          child: const MaterialApp(home: RecurringPaymentsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Agregar Pago'));
      await tester.pumpAndSettle();

      expect(find.text('Presupuesto'), findsOneWidget);
      await tester.tap(find.text('Sin asignar'));
      await tester.pumpAndSettle();

      expect(find.text('Fijo · Arriendo'), findsOneWidget);
      expect(find.text('Meta · Xbox'), findsOneWidget);
    },
  );
}
