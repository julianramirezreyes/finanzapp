import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/core/theme/app_typography.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// One budget category, full width: the plan, what was assigned to goals,
/// and what was already spent. Shared by the household and personal tabs.
class PlanCategoryCard extends StatelessWidget {
  const PlanCategoryCard({
    super.key,
    required this.label,
    required this.color,
    required this.plan,
    required this.assigned,
    required this.spent,
    required this.format,
    required this.assignedOver,
  });

  final String label;
  final Color color;
  final double plan;
  final double assigned;
  final double spent;
  final NumberFormat format;
  final bool assignedOver;

  @override
  Widget build(BuildContext context) {
    final spentOver = spent > plan && plan > 0;
    final alert = spentOver || assignedOver;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: (alert ? AppColors.expense : color).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppSpacing.sm),
        border: Border.all(
          color: alert ? AppColors.expense : color.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                label,
                style: AppTypography.labelSmall.copyWith(
                  color: spentOver ? AppColors.expense : color,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              _amount('Plan', format.format(plan), AppColors.textPrimary),
              _amount(
                'Asignado',
                format.format(assigned),
                assignedOver ? AppColors.expense : AppColors.textSecondary,
              ),
              _amount(
                'Gastado',
                format.format(spent),
                spentOver ? AppColors.expense : color,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// How much of each person's own income stays for their personal budget.
class HouseholdPersonalShare extends StatelessWidget {
  const HouseholdPersonalShare({
    super.key,
    required this.percent,
    required this.mine,
    required this.partner,
    required this.format,
  });

  final int percent;
  final double mine;
  final double partner;
  final NumberFormat format;

  @override
  Widget build(BuildContext context) {
    final subtitle = percent > 0
        ? 'Cada uno se queda con el $percent% de su ingreso.'
        : 'Sube la barra Personal para apartar este dinero.';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: AppSpacing.xs),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppSpacing.sm),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: const BoxDecoration(
                  color: AppColors.primary,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                'Para gastos personales',
                style: AppTypography.labelSmall.copyWith(
                  color: AppColors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            subtitle,
            style: AppTypography.labelSmall.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              _amount('Tú', format.format(mine), AppColors.primary),
              _amount('Pareja', format.format(partner), AppColors.primary),
            ],
          ),
        ],
      ),
    );
  }
}

Widget _amount(String label, String value, Color valueColor) {
  return Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppTypography.labelSmall.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: valueColor,
          ),
        ),
      ],
    ),
  );
}
