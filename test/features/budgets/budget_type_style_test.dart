import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/features/budgets/presentation/budget_type_style.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('expense', () {
    final s = BudgetTypeStyle.of('expense');
    expect(s.label, 'Gasto');
    expect(s.color, AppColors.expense);
    expect(s.icon, Icons.receipt_long);
    expect(s.tooltip, 'Gasto: dinero que se consume');
  });

  test('saving', () {
    final s = BudgetTypeStyle.of('saving');
    expect(s.label, 'Ahorro');
    expect(s.color, AppColors.savings);
    expect(s.icon, Icons.savings);
    expect(s.tooltip, 'Ahorro: dinero que apartas');
  });

  test('investment', () {
    final s = BudgetTypeStyle.of('investment');
    expect(s.label, 'Inversión');
    expect(s.color, AppColors.investment);
    expect(s.icon, Icons.trending_up);
    expect(s.tooltip, 'Inversión: dinero que pones a crecer');
  });

  test('unknown type falls back to expense', () {
    expect(BudgetTypeStyle.of('???').label, 'Gasto');
  });
}
