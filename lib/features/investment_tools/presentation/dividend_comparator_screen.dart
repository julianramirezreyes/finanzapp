import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/core/theme/app_typography.dart';
import 'package:finanzapp_v2/features/investment_tools/domain/dividend_calculator.dart';
import 'package:finanzapp_v2/features/investment_tools/domain/dividend_option.dart';
import 'package:finanzapp_v2/features/investment_tools/presentation/dividend_comparator_controller.dart';
import 'package:finanzapp_v2/features/investment_tools/presentation/helpers/investment_format.dart';
import 'package:finanzapp_v2/features/investment_tools/presentation/widgets/dividend_option_card.dart';
import 'package:finanzapp_v2/features/investment_tools/presentation/widgets/dividend_option_form.dart';
import 'package:finanzapp_v2/shared/ui/dialogs/confirm_dialog.dart';
import 'package:finanzapp_v2/shared/ui/widgets/app_card.dart';
import 'package:finanzapp_v2/shared/ui/widgets/empty_state.dart';
import 'package:finanzapp_v2/shared/ui/widgets/loading_indicator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Comparador de dividendos: en qué empresa rinde más la plata solo por
/// dividendos.
class DividendComparatorScreen extends ConsumerWidget {
  const DividendComparatorScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stateAsync = ref.watch(dividendComparatorProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Comparador de dividendos')),
      floatingActionButton: stateAsync.hasValue
          ? FloatingActionButton(
              key: const Key('dividend-add-button'),
              tooltip: 'Agregar empresa',
              onPressed: () => _addOption(context, ref),
              child: const Icon(Icons.add),
            )
          : null,
      body: stateAsync.when(
        loading: () => const Center(child: LoadingIndicator()),
        error: (e, _) => EmptyState(
          icon: Icons.error_outline,
          title: 'No se pudo cargar el comparador',
          subtitle: '$e',
        ),
        data: (state) => _ComparatorBody(state: state),
      ),
    );
  }
}

Future<void> _addOption(BuildContext context, WidgetRef ref) async {
  final option = await DividendOptionForm.show(context);
  if (option != null) {
    await ref.read(dividendComparatorProvider.notifier).upsertOption(option);
  }
}

class _ComparatorBody extends ConsumerWidget {
  const _ComparatorBody({required this.state});

  final DividendComparatorState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final results = ref.watch(dividendResultsProvider);
    final best = const DividendCalculator().best(results);
    final notifier = ref.read(dividendComparatorProvider.notifier);

    return ListView(
      padding: scrollPaddingWithBottomInset(
        context,
        const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.xxxxl + AppSpacing.xxxl,
        ),
      ),
      children: [
        _GlobalInputsCard(
          amountToInvest: state.amountToInvest,
          usdRate: state.usdRate,
          onAmountChanged: notifier.setAmountToInvest,
          onUsdRateChanged: notifier.setUsdRate,
        ),
        const SizedBox(height: AppSpacing.lg),
        if (state.options.isEmpty)
          _EmptyComparator(
            onAdd: () => _addOption(context, ref),
            onLoadExample: notifier.loadExample,
          )
        else ...[
          if (best != null) ...[
            _BestSummary(result: best),
            const SizedBox(height: AppSpacing.lg),
          ],
          _SortSelector(selected: state.sort, onChanged: notifier.setSort),
          const SizedBox(height: AppSpacing.md),
          for (var i = 0; i < results.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: DividendOptionCard(
                key: Key('dividend-option-card-${results[i].option.id}'),
                result: results[i],
                rank: i + 1,
                isBest: best?.option.id == results[i].option.id,
                onEdit: () async {
                  final edited = await DividendOptionForm.show(
                    context,
                    initial: results[i].option,
                  );
                  if (edited != null) await notifier.upsertOption(edited);
                },
                onDelete: () async {
                  final ok = await ConfirmDialog.show(
                    context,
                    title: 'Eliminar empresa',
                    message:
                        '¿Quitar ${results[i].option.name} de la comparación?',
                    confirmText: 'Eliminar',
                    icon: Icons.delete_outline,
                    isDestructive: true,
                  );
                  if (ok == true) {
                    await notifier.removeOption(results[i].option.id);
                  }
                },
              ),
            ),
        ],
        const SizedBox(height: AppSpacing.sm),
        const _DisclaimerCard(),
      ],
    );
  }
}

/// Monto a invertir y tasa del dólar.
class _GlobalInputsCard extends StatefulWidget {
  const _GlobalInputsCard({
    required this.amountToInvest,
    required this.usdRate,
    required this.onAmountChanged,
    required this.onUsdRateChanged,
  });

  final double amountToInvest;
  final double usdRate;
  final ValueChanged<double> onAmountChanged;
  final ValueChanged<double> onUsdRateChanged;

  @override
  State<_GlobalInputsCard> createState() => _GlobalInputsCardState();
}

class _GlobalInputsCardState extends State<_GlobalInputsCard> {
  late final TextEditingController _amount;
  late final TextEditingController _usd;

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(text: _initial(widget.amountToInvest));
    _usd = TextEditingController(text: _initial(widget.usdRate));
  }

  @override
  void didUpdateWidget(covariant _GlobalInputsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Si el valor cambió desde fuera (ej. "Cargar ejemplo"), refleja el nuevo.
    _sync(_amount, widget.amountToInvest);
    _sync(_usd, widget.usdRate);
  }

  void _sync(TextEditingController c, double value) {
    final current = parseLocalizedNumber(c.text) ?? 0;
    if (current != value) c.text = _initial(value);
  }

  String _initial(double v) => v > 0 ? InvestmentFormat.decimal(v) : '';

  @override
  void dispose() {
    _amount.dispose();
    _usd.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('dividend-amount-field'),
            controller: _amount,
            keyboardType: TextInputType.number,
            inputFormatters: [ThousandsInputFormatter()],
            style: AppTypography.titleLarge,
            decoration: const InputDecoration(
              labelText: 'Monto a invertir',
              hintText: 'Ej: 4.000.000',
              suffixText: 'COP',
              prefixIcon: Icon(Icons.savings_outlined),
            ),
            onChanged: (v) =>
                widget.onAmountChanged(parseLocalizedNumber(v) ?? 0),
          ),
          const SizedBox(height: AppSpacing.lg),
          TextField(
            key: const Key('dividend-usd-field'),
            controller: _usd,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [ThousandsInputFormatter(allowDecimals: true)],
            decoration: const InputDecoration(
              labelText: 'Tasa del dólar (COP por USD)',
              hintText: 'Ej: 4.000',
              suffixText: 'COP',
              prefixIcon: Icon(Icons.currency_exchange),
              helperText: 'Para convertir valores en USD',
            ),
            onChanged: (v) =>
                widget.onUsdRateChanged(parseLocalizedNumber(v) ?? 0),
          ),
        ],
      ),
    );
  }
}

/// Resumen de la mejor opción (foco principal de la pantalla).
class _BestSummary extends StatelessWidget {
  const _BestSummary({required this.result});

  final DividendResult result;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('dividend-best-summary'),
      padding: const EdgeInsets.all(AppSpacing.xl),
      decoration: BoxDecoration(
        gradient: AppColors.primaryGradient,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Te conviene más',
            style: AppTypography.labelLarge.copyWith(
              color: AppColors.textOnPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            result.option.name,
            style: AppTypography.displaySmall.copyWith(
              color: AppColors.textOnPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            '${InvestmentFormat.cop(result.netAnnualIncome)} al año',
            style: AppTypography.balanceSmall.copyWith(
              color: AppColors.textOnPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '${InvestmentFormat.cop(result.netMonthlyIncome)} al mes · '
            'rendimiento ${InvestmentFormat.percent(result.netYieldPercent)}',
            style: AppTypography.bodyLarge.copyWith(
              color: AppColors.textOnPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _SortSelector extends StatelessWidget {
  const _SortSelector({required this.selected, required this.onChanged});

  final DividendSort selected;
  final ValueChanged<DividendSort> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Ordenar por', style: AppTypography.titleSmall),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final s in DividendSort.values)
              ChoiceChip(
                key: Key('dividend-sort-${s.name}'),
                label: Text(s.label),
                selected: s == selected,
                showCheckmark: false,
                backgroundColor: context.surface,
                selectedColor: context.stateFill(AppColors.primary),
                side: BorderSide(
                  color: s == selected ? AppColors.primary : context.border,
                ),
                labelStyle: AppTypography.labelLarge.copyWith(
                  color: s == selected
                      ? AppColors.primaryDark
                      : context.onSurface,
                ),
                onSelected: (_) => onChanged(s),
              ),
          ],
        ),
      ],
    );
  }
}

class _EmptyComparator extends StatelessWidget {
  const _EmptyComparator({required this.onAdd, required this.onLoadExample});

  final VoidCallback onAdd;
  final VoidCallback onLoadExample;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        EmptyState(
          icon: Icons.payments_outlined,
          iconColor: AppColors.primary,
          title: 'Agrega empresas para comparar',
          subtitle:
              'Ejemplo: GEB a 3.000 \$ que paga 100 \$ al año rinde 3,33 %. '
              'NVIDIA a 421.360 \$ que paga 0,25 USD trimestral rinde cerca '
              'de 0,95 %.',
          actionLabel: 'Agregar empresa',
          onAction: onAdd,
        ),
        TextButton.icon(
          key: const Key('dividend-load-example'),
          onPressed: onLoadExample,
          icon: const Icon(Icons.lightbulb_outline),
          label: const Text('Ver ejemplo con GEB y NVIDIA'),
        ),
      ],
    );
  }
}

class _DisclaimerCard extends StatelessWidget {
  const _DisclaimerCard();

  static const _points = [
    'Usa el precio actual de la acción, no el precio al que compraste.',
    'Los dividendos pueden cambiar o suspenderse; usa el último pago como referencia.',
    'La retención varía según el país y el monto; ajústala en cada empresa.',
    'Solo cuenta dividendos: no incluye valorización de la acción ni comisiones.',
  ];

  @override
  Widget build(BuildContext context) {
    return AppCard(
      backgroundColor: context.stateFill(AppColors.info),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.info_outline, color: AppColors.info),
              const SizedBox(width: AppSpacing.sm),
              Text('Ten en cuenta', style: AppTypography.titleSmall),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final p in _points)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text('• $p', style: AppTypography.bodyMedium),
            ),
        ],
      ),
    );
  }
}
