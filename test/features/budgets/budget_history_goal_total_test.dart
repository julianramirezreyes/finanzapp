import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/budgets/presentation/budget_history_screen.dart';
import 'package:finanzapp_v2/features/transactions/data/transactions_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// es_CO currency uses a non-breaking space before the symbol.
const String _nb = ' ';

void main() {
  testWidgets(
    'una meta de gasto muestra el acumulado contra el total, no contra la cuota',
    (tester) async {
      final budget = Budget(
        id: 'goal-1',
        userId: 'user-1',
        category: 'Xbox y Tv 4k',
        limitAmount: 6000000,
        period: 'monthly',
        type: 'expense',
        isRecurrent: false,
        months: 12,
        monthlyQuota: 500000,
        currentAmount: 1000000,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            budgetTransactionsProvider(
              budget.id,
            ).overrideWith((ref) async => []),
          ],
          child: MaterialApp(home: BudgetHistoryScreen(budget: budget)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Acumulado'), findsOneWidget);
      expect(
        find.textContaining('1.000.000$_nb\$ / 6.000.000$_nb\$'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Al mes: 500.000$_nb\$'),
        findsOneWidget,
      );
    },
  );
}
