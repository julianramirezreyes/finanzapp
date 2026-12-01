import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:flutter/material.dart';

/// Label, icon, tint and explanation for a goal type (expense/saving/investment).
class BudgetTypeStyle {
  final String label;
  final IconData icon;
  final Color color;
  final String tooltip;

  const BudgetTypeStyle._(this.label, this.icon, this.color, this.tooltip);

  static const _expense = BudgetTypeStyle._(
    'Gasto',
    Icons.receipt_long,
    AppColors.expense,
    'Gasto: dinero que se consume',
  );
  static const _saving = BudgetTypeStyle._(
    'Ahorro',
    Icons.savings,
    AppColors.savings,
    'Ahorro: dinero que apartas',
  );
  static const _investment = BudgetTypeStyle._(
    'Inversión',
    Icons.trending_up,
    AppColors.investment,
    'Inversión: dinero que pones a crecer',
  );

  /// Unknown types fall back to expense.
  static BudgetTypeStyle of(String type) => switch (type) {
    'saving' => _saving,
    'investment' => _investment,
    _ => _expense,
  };
}
