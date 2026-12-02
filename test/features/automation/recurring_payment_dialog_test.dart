import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/automation/data/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_schedule.dart';
import 'package:finanzapp_v2/features/automation/presentation/recurring_payments_screen.dart';
import 'package:finanzapp_v2/features/budgets/data/budgets_provider.dart';
import 'package:finanzapp_v2/features/household/data/household_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes/fake_automation_repository.dart';

void main() {
  testWidgets('crear closes the dialog and keeps the typed amount', (
    tester,
  ) async {
    final repo = FakeAutomationRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          automationRepositoryProvider.overrideWithValue(repo),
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
          budgetsListProvider(null).overrideWith((ref) async => []),
        ],
        child: const MaterialApp(home: RecurringPaymentsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Agregar Pago'));
    await tester.pumpAndSettle();

    expect(find.text('Día del mes'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(1), '109900');
    await tester.pump();

    expect(find.text('109.900'), findsOneWidget);

    await tester.tap(find.text('Crear'));
    await tester.pumpAndSettle();

    expect(find.text('Nuevo Pago'), findsNothing);
    expect(repo.created, hasLength(1));
    expect(repo.created.single.amount, 109900);
    expect(repo.created.single.frequency, 'monthly');
    expect(
      calendarDate(repo.created.single.nextExecutionDate),
      bogotaToday(),
    );
  });
}
