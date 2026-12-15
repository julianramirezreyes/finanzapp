import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/core/theme/app_typography.dart';
import 'package:finanzapp_v2/features/investment_tools/domain/dividend_calculator.dart';
import 'package:finanzapp_v2/features/investment_tools/domain/dividend_option.dart';
import 'package:finanzapp_v2/features/investment_tools/presentation/helpers/investment_format.dart';
import 'package:finanzapp_v2/shared/ui/widgets/app_card.dart';
import 'package:flutter/material.dart';

/// Tarjeta con el resultado de una empresa en el comparador.
class DividendOptionCard extends StatelessWidget {
  const DividendOptionCard({
    super.key,
    required this.result,
    required this.rank,
    required this.isBest,
    required this.onEdit,
    required this.onDelete,
  });

  final DividendResult result;
  final int rank;
  final bool isBest;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final option = result.option;
    final accent = isBest ? AppColors.primary : AppColors.textSecondary;

    return Container(
      decoration: isBest
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
              border: Border.all(color: AppColors.primary, width: 2),
            )
          : null,
      child: AppCard(
        onTap: onEdit,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: AppSpacing.xxxl,
                  height: AppSpacing.xxxl,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: context.stateFill(accent),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$rank',
                    style: AppTypography.titleSmall.copyWith(color: accent),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        option.name,
                        style: AppTypography.titleLarge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(_subtitle(option), style: AppTypography.bodySmall),
                    ],
                  ),
                ),
                if (isBest) const _BestBadge(),
                PopupMenuButton<String>(
                  tooltip: 'Opciones',
                  icon: const Icon(Icons.more_vert),
                  onSelected: (v) => v == 'edit' ? onEdit() : onDelete(),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Editar')),
                    PopupMenuItem(value: 'delete', child: Text('Eliminar')),
                  ],
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            if (result.missingUsdRate)
              const _Warning(
                text: 'Escribe la tasa del dólar para calcular esta opción.',
              )
            else ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Dividendo neto al año',
                          style: AppTypography.labelMedium,
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          InvestmentFormat.cop(result.netAnnualIncome),
                          key: Key('dividend-annual-${option.id}'),
                          style: AppTypography.balanceSmall.copyWith(
                            color: result.netAnnualIncome > 0
                                ? AppColors.income
                                : context.onSurface,
                          ),
                        ),
                        Text(
                          '${InvestmentFormat.cop(result.netMonthlyIncome)} al mes',
                          style: AppTypography.bodyMedium.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('Rendimiento', style: AppTypography.labelMedium),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        InvestmentFormat.percent(result.netYieldPercent),
                        key: Key('dividend-yield-${option.id}'),
                        style: AppTypography.headlineMedium,
                      ),
                      if (option.withholdingPercent > 0)
                        Text(
                          '${InvestmentFormat.percent(result.grossYieldPercent)} bruto',
                          style: AppTypography.bodySmall,
                        ),
                    ],
                  ),
                ],
              ),
              if (result.cannotAffordShare) ...[
                const SizedBox(height: AppSpacing.md),
                _Warning(
                  text:
                      'El monto no alcanza para una acción (cuesta ${InvestmentFormat.cop(result.priceCop)}).',
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: context.subtleFill(),
                  borderRadius: BorderRadius.circular(AppSpacing.buttonRadius),
                ),
                child: Column(
                  children: [
                    _Metric(
                      label: 'Acciones que compras',
                      value: InvestmentFormat.integer(result.shares),
                      valueKey: Key('dividend-shares-${option.id}'),
                    ),
                    _Metric(
                      label: 'Inviertes',
                      value: InvestmentFormat.cop(result.invested),
                    ),
                    _Metric(
                      label: 'Te sobra',
                      value: InvestmentFormat.cop(result.leftover),
                    ),
                    _Metric(
                      label: 'Dividendo por acción al año',
                      value: InvestmentFormat.cop(
                        result.annualDividendPerShareCop,
                      ),
                    ),
                    _Metric(
                      label: 'Recuperas lo invertido en',
                      value: result.yearsToRecover == null
                          ? '—'
                          : '${InvestmentFormat.oneDecimal(result.yearsToRecover!)} años',
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _subtitle(DividendOption o) {
    final price = InvestmentFormat.withCurrency(o.price, o.priceCurrency.label);
    final dividend = InvestmentFormat.withCurrency(
      o.dividendPerPayment,
      o.dividendCurrency.label,
    );
    final withholding = o.withholdingPercent > 0
        ? ' · Retención ${InvestmentFormat.decimal(o.withholdingPercent)} %'
        : '';
    return 'Precio $price · Dividendo $dividend · '
        '${o.frequency.label}$withholding';
  }
}

class _BestBadge extends StatelessWidget {
  const _BestBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('dividend-best-badge'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
      ),
      child: Text(
        'Mejor opción',
        style: AppTypography.labelMedium.copyWith(
          color: AppColors.textOnPrimary,
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, this.valueKey});

  final String label;
  final String value;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: AppTypography.bodyMedium.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ),
          Text(value, key: valueKey, style: AppTypography.amountSmall),
        ],
      ),
    );
  }
}

class _Warning extends StatelessWidget {
  const _Warning({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: context.stateFill(AppColors.warning),
        borderRadius: BorderRadius.circular(AppSpacing.buttonRadius),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: AppColors.warning,
            size: AppSpacing.iconSizeMedium,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(text, style: AppTypography.bodyMedium)),
        ],
      ),
    );
  }
}
