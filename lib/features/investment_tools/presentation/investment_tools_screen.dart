import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/core/theme/app_typography.dart';
import 'package:finanzapp_v2/features/investment_tools/presentation/widgets/investment_tool_card.dart';
import 'package:finanzapp_v2/shared/ui/animations/fade_slide.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Rutas de la sección.
class InvestmentToolsRoutes {
  InvestmentToolsRoutes._();

  static const String hub = '/investment-tools';
  static const String dividendComparator = '/investment-tools/dividends';
}

/// Una herramienta disponible en el hub.
class InvestmentTool {
  const InvestmentTool({
    required this.icon,
    required this.title,
    required this.description,
    required this.route,
    this.color = AppColors.investment,
  });

  final IconData icon;
  final String title;
  final String description;
  final String route;
  final Color color;
}

/// Catálogo de herramientas. Para sumar una nueva, agrégala aquí y registra su
/// ruta en lib/router.dart.
const List<InvestmentTool> investmentTools = [
  InvestmentTool(
    icon: Icons.payments_outlined,
    title: 'Comparador de dividendos',
    description:
        'Compara en qué empresa te rinde más la plata según los dividendos que paga.',
    route: InvestmentToolsRoutes.dividendComparator,
    color: AppColors.primary,
  ),
];

/// Hub "Herramientas de inversión": lista de herramientas disponibles.
class InvestmentToolsScreen extends StatelessWidget {
  const InvestmentToolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Herramientas de inversión')),
      body: ListView(
        padding: scrollPaddingWithBottomInset(
          context,
          const EdgeInsets.all(AppSpacing.lg),
        ),
        children: [
          Text(
            'Calculadoras para decidir dónde poner tu plata.',
            style: AppTypography.bodyLarge.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          for (var i = 0; i < investmentTools.length; i++)
            FadeSlideTransition(
              index: i,
              child: Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: InvestmentToolCard(
                  key: Key('investment-tool-${investmentTools[i].route}'),
                  icon: investmentTools[i].icon,
                  title: investmentTools[i].title,
                  description: investmentTools[i].description,
                  color: investmentTools[i].color,
                  onTap: () => context.push(investmentTools[i].route),
                ),
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              const Icon(
                Icons.auto_awesome_outlined,
                size: AppSpacing.iconSizeSmall,
                color: AppColors.textMuted,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'Pronto habrá más herramientas en esta sección.',
                  style: AppTypography.bodySmall,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
