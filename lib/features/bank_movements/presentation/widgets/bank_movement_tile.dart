import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/core/theme/app_typography.dart';
import 'package:finanzapp_v2/features/bank_movements/domain/bank_movement.dart';
import 'package:finanzapp_v2/features/bank_movements/domain/bank_movement_filters.dart';
import 'package:finanzapp_v2/shared/ui/widgets/app_card.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

final NumberFormat bankCurrency = NumberFormat.currency(
  symbol: '\$',
  decimalDigits: 0,
  locale: 'es_CO',
);

/// Visual treatment of a movement from the bank's point of view.
({Color color, IconData icon, String prefix}) bankMovementStyle(
  BankMovement m,
) {
  switch (m.flow) {
    case BankMovementFlow.inflow:
      return (
        color: AppColors.income,
        icon: m.kind == BankMovementKind.transfer
            ? Icons.call_received_rounded
            : Icons.arrow_downward_rounded,
        prefix: '+ ',
      );
    case BankMovementFlow.outflow:
      return (
        color: AppColors.expense,
        icon: m.kind == BankMovementKind.transfer
            ? Icons.call_made_rounded
            : Icons.arrow_upward_rounded,
        prefix: '- ',
      );
    case BankMovementFlow.cardPurchase:
      return (
        color: AppColors.warning,
        icon: Icons.credit_card_rounded,
        prefix: '',
      );
    case BankMovementFlow.internal:
      return (
        color: AppColors.info,
        icon: Icons.swap_horiz_rounded,
        prefix: '',
      );
    case BankMovementFlow.cardPaymentReceived:
      return (
        color: AppColors.info,
        icon: Icons.credit_score_rounded,
        prefix: '',
      );
  }
}

String bankMovementSubtitle(BankMovement m) {
  final parts = <String>[m.sourceLabel];
  final other = m.counterpartyLabel;
  if (other != null && other.isNotEmpty) {
    switch (m.flow) {
      case BankMovementFlow.inflow:
        parts.add(
          m.kind == BankMovementKind.cardPayment
              ? 'pagada desde $other'
              : 'desde $other',
        );
      case BankMovementFlow.outflow:
        parts.add(
          m.kind == BankMovementKind.cardPayment
              ? 'pago $other'
              : 'hacia $other',
        );
      default:
        parts.add(other);
    }
  }
  if (m.transaction.context == 'household') parts.add('Hogar');
  return parts.join(' · ');
}

class BankMovementTile extends StatelessWidget {
  const BankMovementTile({
    super.key,
    required this.movement,
    this.showTime = true,
    this.onTap,
  });

  final BankMovement movement;
  final bool showTime;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final m = movement;
    final t = m.transaction;
    final style = bankMovementStyle(m);
    final title = t.description.trim().isNotEmpty ? t.description : t.category;
    final time = DateFormat.Hm('es_CO').format(bogotaTime(t.date));

    return AppCard(
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      padding: const EdgeInsets.all(AppSpacing.md),
      onTap: onTap,
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
              color: context.stateFill(style.color),
              borderRadius: BorderRadius.circular(AppSpacing.buttonRadius),
            ),
            child: Icon(
              style.icon,
              color: style.color,
              size: AppSpacing.iconSizeMedium,
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTypography.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  [
                    if (showTime) time,
                    if (t.description.trim().isNotEmpty) t.category,
                    bankMovementSubtitle(m),
                  ].join(' · '),
                  style: AppTypography.labelSmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${style.prefix}${bankCurrency.format(m.amount)}',
                style: AppTypography.amountSmall.copyWith(
                  color: style.color,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (m.flow == BankMovementFlow.cardPurchase)
                Text(
                  'Tarjeta',
                  style: AppTypography.labelSmall.copyWith(
                    color: AppColors.warning,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
