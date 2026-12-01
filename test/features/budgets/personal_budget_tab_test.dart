import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/features/budgets/domain/personal_income.dart';
import 'package:finanzapp_v2/features/budgets/presentation/widgets/plan_category_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import '../../support/budgets_tab_harness.dart';

final _currency = NumberFormat.currency(
  symbol: '\$',
  decimalDigits: 0,
  locale: 'es_CO',
);

Text _amountIn(WidgetTester tester, String category, String value) {
  final card = find.byWidgetPredicate(
    (widget) => widget is PlanCategoryCard && widget.label == category,
  );
  return tester.widget<Text>(
    find.descendant(of: card, matching: find.text(value)),
  );
}

void main() {
  group('PersonalBudgetTab — Presupuestado vs Plan row + chip captions', () {
    testWidgets(
      'i — row shows allocated/plan totals, chip caption shows allocated AND cap',
      (tester) async {
        // income 1,000,000 @ 50/30/20 -> caps 500k/300k/200k.
        final budgets = [
          fakeBudgetMeta(id: 'e1', type: 'expense', monthlyQuota: 200000),
          fakeBudgetMeta(id: 's1', type: 'saving', monthlyQuota: 100000),
          fakeBudgetMeta(id: 'i1', type: 'investment', monthlyQuota: 50000),
        ];

        await pumpPersonalBudgetTab(
          tester,
          config: fakePersonalConfig(),
          budgets: budgets,
        );

        expect(find.text('Presupuestado vs Plan'), findsOneWidget);
        final totalAllocated = 200000 + 100000 + 50000;
        const totalPlan = 500000 + 300000 + 200000;
        expect(
          find.text(
            '${_currency.format(totalAllocated)} / ${_currency.format(totalPlan)}',
          ),
          findsOneWidget,
        );

        expect(
          find.descendant(
            of: find.byWidgetPredicate(
              (widget) =>
                  widget is PlanCategoryCard && widget.label == 'Gastos',
            ),
            matching: find.text(_currency.format(200000)),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byWidgetPredicate(
              (widget) =>
                  widget is PlanCategoryCard && widget.label == 'Gastos',
            ),
            matching: find.text(_currency.format(500000)),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'ii — row/chip shift to alert tone when hasAnyCategoryOver, incl. zero-cap-with-allocation',
      (tester) async {
        // pctInvestment = 0 -> investAmt cap = 0; an investment meta with
        // monthlyQuota > 0 is unconditionally over-allocated (R2.3/ADR-6).
        final budgets = [
          fakeBudgetMeta(id: 'e1', type: 'expense', monthlyQuota: 100000),
          fakeBudgetMeta(id: 'i1', type: 'investment', monthlyQuota: 10000),
        ];

        await pumpPersonalBudgetTab(
          tester,
          config: fakePersonalConfig(
            pctExpense: 50,
            pctSavings: 50,
            pctInvestment: 0,
          ),
          budgets: budgets,
        );

        expect(
          tester.widget<Text>(find.text('Presupuestado vs Plan')).style?.color,
          AppColors.expense,
        );
        expect(
          _amountIn(tester, 'Inversión', _currency.format(10000)).style?.color,
          AppColors.expense,
        );
      },
    );

    testWidgets(
      'iii — divergent tone: healthy on spend, over on allocation, same category',
      (tester) async {
        // saving cap = 300,000 (30% of 1,000,000). Allocated 400,000 (OVER),
        // but consumed only 50,000 (well under cap) -> consumption stays
        // healthy while allocation independently shows the alert tone.
        final budgets = [
          fakeBudgetMeta(
            id: 's1',
            type: 'saving',
            monthlyQuota: 400000,
            currentAmount: 50000,
          ),
        ];

        await pumpPersonalBudgetTab(
          tester,
          config: fakePersonalConfig(),
          budgets: budgets,
        );

        expect(
          _amountIn(tester, 'Ahorro', _currency.format(50000)).style?.color,
          AppColors.savings,
        );
        expect(
          _amountIn(tester, 'Ahorro', _currency.format(400000)).style?.color,
          AppColors.expense,
        );
      },
    );

    testWidgets(
      'el plan es el disponible del hogar más los ingresos con nombre',
      (tester) async {
        // Ingreso del hogar 800.000, sin metas del hogar -> disponible 800.000.
        // Negocio 200.000 -> plan 1.000.000. 50% de gastos = 500.000, no 100.000.
        await pumpPersonalBudgetTab(
          tester,
          config: fakePersonalConfig(personalIncome: 0),
          budgets: const [],
          household: fakeHousehold(),
          householdConfig: fakeHouseholdConfig(
            incomeA: 800000,
            incomeB: 200000,
          ),
          incomes: const [
            PersonalIncome(id: 'negocio', name: 'Negocio', amount: 200000),
          ],
        );

        expect(find.text('Ingresos por fuera del hogar'), findsOneWidget);
        expect(
          find.text('Para tu plan: ${_currency.format(1000000)}'),
          findsOneWidget,
        );
        expect(find.text('50% (${_currency.format(500000)})'), findsOneWidget);
      },
    );
  });
}
