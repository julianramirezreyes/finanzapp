import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'package:finanzapp_v2/features/budgets/data/budget_config_provider.dart';
import 'package:finanzapp_v2/features/budgets/data/budget_config_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/budget_repository.dart';
import 'package:finanzapp_v2/features/budgets/data/budgets_provider.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget_config.dart';
import 'package:finanzapp_v2/features/household/data/household_provider.dart';
import 'package:finanzapp_v2/features/auth/presentation/auth_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:finanzapp_v2/features/budgets/presentation/widgets/budget_card.dart';
import 'package:finanzapp_v2/features/budgets/presentation/widgets/plan_category_card.dart';
import 'package:finanzapp_v2/features/budgets/presentation/widgets/budget_form_dialog.dart';
import 'package:finanzapp_v2/features/budgets/presentation/budget_allocation.dart';
import 'package:finanzapp_v2/features/budgets/presentation/budget_consumption.dart';
import 'package:finanzapp_v2/features/budgets/presentation/budget_history_screen.dart';
import 'package:finanzapp_v2/features/budgets/presentation/helpers/confirm_delete_budget.dart';
import 'package:finanzapp_v2/features/budgets/presentation/reorder_budgets_action.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/shared/format/cop_amount.dart';
import 'package:intl/intl.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/core/theme/app_typography.dart';
import 'package:finanzapp_v2/shared/ui/widgets/app_card.dart';

class HouseholdBudgetTab extends ConsumerStatefulWidget {
  const HouseholdBudgetTab({super.key});

  @override
  ConsumerState<HouseholdBudgetTab> createState() => _HouseholdBudgetTabState();
}

enum _HouseholdReorderPhase { idle, saving }

class _HouseholdBudgetTabState extends ConsumerState<HouseholdBudgetTab> {
  final _incomeAController = TextEditingController();
  final _incomeBController = TextEditingController();
  double _pctExpense = 50;
  double _pctSavings = 30;
  double _pctInvestment = 20;
  double _pctPersonal = 0;
  bool _isInit = false;
  List<Budget>? _confirmedBudgets;
  List<String>? _optimisticOrderIds;
  _HouseholdReorderPhase _reorderPhase = _HouseholdReorderPhase.idle;
  int _reorderGeneration = 0;

  bool get _isReordering => _reorderPhase != _HouseholdReorderPhase.idle;

  List<Budget> _visibleBudgets(List<Budget> canonicalBudgets) {
    _confirmedBudgets = List<Budget>.unmodifiable(canonicalBudgets);
    final optimisticOrderIds = _optimisticOrderIds;
    if (optimisticOrderIds == null) return canonicalBudgets;
    final budgetsById = {
      for (final budget in canonicalBudgets) budget.id: budget,
    };
    final rebased = optimisticOrderIds
        .map((budgetId) => budgetsById[budgetId])
        .whereType<Budget>()
        .toList(growable: false);
    if (rebased.length != canonicalBudgets.length) {
      _optimisticOrderIds = null;
      return canonicalBudgets;
    }
    return rebased;
  }

  void _acceptCanonicalBudgets(List<Budget> budgets) {
    if (!mounted) return;
    setState(() {
      _confirmedBudgets = List<Budget>.unmodifiable(budgets);
      if (!_isReordering) _optimisticOrderIds = null;
    });
  }

  Future<List<Budget>> _refreshCanonicalBudgets(String householdId) async {
    final target = budgetsListProvider(householdId);
    ref.invalidate(target);
    return ref.read(target.future);
  }

  void _startReorder({
    required String householdId,
    required List<Budget> visibleBudgets,
    required int oldIndex,
    required int newIndex,
  }) {
    if (_isReordering) return;
    final confirmedBudgets =
        _confirmedBudgets ?? List<Budget>.unmodifiable(visibleBudgets);
    final intent = BudgetReorderIntent.tryFromDrag(
      budgets: visibleBudgets,
      oldIndex: oldIndex,
      newIndex: newIndex,
    );
    final optimistic = intent?.applyTo(visibleBudgets);
    if (intent == null || optimistic == null) return;
    final generation = ++_reorderGeneration;
    setState(() {
      _reorderPhase = _HouseholdReorderPhase.saving;
      _optimisticOrderIds = optimistic
          .map((budget) => budget.id)
          .toList(growable: false);
    });
    _persistReorder(
      householdId: householdId,
      generation: generation,
      budgets: confirmedBudgets,
      intent: intent,
    );
  }

  Future<void> _persistReorder({
    required String householdId,
    required int generation,
    required List<Budget> budgets,
    required BudgetReorderIntent intent,
  }) async {
    final repository = ref.read(budgetRepositoryProvider);
    final result = await executeBudgetReorder(
      repository: repository,
      budgets: budgets,
      intent: intent,
      refreshCanonical: () => _refreshCanonicalBudgets(householdId),
      persistReorder: (items) =>
          repository.reorderBudgets(items, householdId: householdId),
    );
    if (!mounted || generation != _reorderGeneration) return;
    setState(() {
      _reorderPhase = _HouseholdReorderPhase.idle;
      _optimisticOrderIds = null;
      if (result.isSuccess) {
        _confirmedBudgets = List<Budget>.unmodifiable(result.budgets);
      }
    });
    if (result.isSuccess || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.isConflict
              ? 'La lista cambió. Actualiza e intenta reordenar de nuevo.'
              : 'No se pudo guardar el orden. Intenta nuevamente.',
        ),
      ),
    );
  }

  @override
  void dispose() {
    _incomeAController.dispose();
    _incomeBController.dispose();
    super.dispose();
  }

  void _initializeValues({
    required BudgetConfig config,
    required String currentUserId,
    required String householdUserAId,
  }) {
    if (_isInit) return;
    final isUserA = currentUserId == householdUserAId;
    _incomeAController.text = formatCopValue(
      isUserA ? config.incomeA : config.incomeB,
    );
    _incomeBController.text = formatCopValue(
      isUserA ? config.incomeB : config.incomeA,
    );
    _pctExpense = config.pctExpense.toDouble();
    _pctSavings = config.pctSavings.toDouble();
    _pctInvestment = config.pctInvestment.toDouble();
    _pctPersonal = config.pctPersonal.toDouble();
    _isInit = true;
  }

  Future<void> _saveConfig({
    required String householdId,
    required BudgetConfig existingConfig,
    required String currentUserId,
    required String householdUserAId,
  }) async {
    final mine = parseCopInput(_incomeAController.text) ?? 0;
    final partner = parseCopInput(_incomeBController.text) ?? 0;
    final isUserA = currentUserId == householdUserAId;
    final newConfig = BudgetConfig(
      id: '',
      householdId: householdId,
      incomeA: isUserA ? mine : partner,
      incomeB: isUserA ? partner : mine,
      pctExpense: _pctExpense.round(),
      pctSavings: _pctSavings.round(),
      pctInvestment: _pctInvestment.round(),
      pctPersonal: _pctPersonal.round(),
      splitMethod: existingConfig.splitMethod,
      customSplitA: existingConfig.customSplitA,
      customSplitB: existingConfig.customSplitB,
      personalIncome: existingConfig.personalIncome,
      updatedAt: DateTime.now(),
    );
    try {
      await ref.read(budgetConfigRepositoryProvider).upsertConfig(newConfig);
      ref.invalidate(budgetConfigProvider);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Configuración guardada')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error al guardar: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final householdAsync = ref.watch(householdProvider);
    final currentUser = ref.watch(userProvider);

    return householdAsync.when(
      data: (household) {
        if (household == null) {
          return const Center(child: Text("No tienes un hogar activo."));
        }
        if (currentUser == null) {
          return const Center(child: CircularProgressIndicator());
        }

        final configAsync = ref.watch(
          budgetConfigProvider((type: 'household', householdId: household.id)),
        );

        return configAsync.when(
          data: (config) {
            _initializeValues(
              config: config,
              currentUserId: currentUser.id,
              householdUserAId: household.userAId,
            );

            final incomeA = parseCopInput(_incomeAController.text) ?? 0;
            final incomeB = parseCopInput(_incomeBController.text) ?? 0;
            final totalIncome = incomeA + incomeB;
            final totalPct =
                _pctExpense + _pctSavings + _pctInvestment + _pctPersonal;
            final isInvalid = totalPct != 100;
            final currency = NumberFormat.currency(
              symbol: '\$',
              decimalDigits: 0,
              locale: 'es_CO',
            );

            return SingleChildScrollView(
              padding: scrollPaddingWithBottomInset(
                context,
                const EdgeInsets.all(AppSpacing.lg),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Ingresos Proyectados',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _incomeAController,
                                keyboardType: TextInputType.number,
                                inputFormatters: const [CopAmountFormatter()],
                                decoration: InputDecoration(
                                  labelText: 'Tu Ingreso',
                                  prefixIcon: const Icon(Icons.person_outline),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(
                                      AppSpacing.inputRadius,
                                    ),
                                  ),
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Expanded(
                              child: TextField(
                                controller: _incomeBController,
                                keyboardType: TextInputType.number,
                                inputFormatters: const [CopAmountFormatter()],
                                decoration: InputDecoration(
                                  labelText: 'Ingreso Pareja',
                                  prefixIcon: const Icon(Icons.person_outline),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(
                                      AppSpacing.inputRadius,
                                    ),
                                  ),
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Container(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: context.stateFill(AppColors.primary),
                            borderRadius: BorderRadius.circular(
                              AppSpacing.buttonRadius,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.account_balance_wallet,
                                color: AppColors.primary,
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Text(
                                'Total Hogar: ${currency.format(totalIncome)}',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(
                                      color: AppColors.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Distribución',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.md,
                                vertical: AppSpacing.xs,
                              ),
                              decoration: BoxDecoration(
                                color: context.stateFill(
                                  isInvalid
                                      ? AppColors.expense
                                      : AppColors.income,
                                ),
                                borderRadius: BorderRadius.circular(
                                  AppSpacing.chipRadius,
                                ),
                              ),
                              child: Text(
                                '${totalPct.toStringAsFixed(0)}%',
                                style: TextStyle(
                                  color: isInvalid
                                      ? AppColors.expense
                                      : AppColors.income,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (isInvalid) ...[
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            'La suma debe ser 100%',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: AppColors.expense),
                          ),
                        ],
                        const SizedBox(height: AppSpacing.lg),
                        _buildSlider(
                          'Gastos',
                          _pctExpense,
                          AppColors.expense,
                          (v) {
                            setState(() => _pctExpense = v);
                          },
                          totalIncome * (_pctExpense / 100),
                          currency,
                        ),
                        _buildSlider(
                          'Ahorro',
                          _pctSavings,
                          AppColors.savings,
                          (v) {
                            setState(() => _pctSavings = v);
                          },
                          totalIncome * (_pctSavings / 100),
                          currency,
                        ),
                        _buildSlider(
                          'Inversión',
                          _pctInvestment,
                          AppColors.investment,
                          (v) {
                            setState(() => _pctInvestment = v);
                          },
                          totalIncome * (_pctInvestment / 100),
                          currency,
                        ),
                        _buildSlider(
                          'Personal',
                          _pctPersonal,
                          AppColors.primary,
                          (v) {
                            setState(() => _pctPersonal = v);
                          },
                          totalIncome * (_pctPersonal / 100),
                          currency,
                        ),
                        Text(
                          'De cada ingreso, este porcentaje queda para los gastos personales.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: AppColors.textSecondary),
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: isInvalid
                                ? null
                                : () => _saveConfig(
                                    householdId: household.id,
                                    existingConfig: config,
                                    currentUserId: currentUser.id,
                                    householdUserAId: household.userAId,
                                  ),
                            child: const Text('Guardar Configuración'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  _buildPreviewBar(
                    context,
                    totalIncome,
                    currency,
                    household.id,
                    ref,
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  _buildGoalsSection(context, ref, household.id),
                ],
              ),
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, s) => Center(child: Text("Error: $e")),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, s) => Center(child: Text("Error: $e")),
    );
  }

  Widget _buildSlider(
    String label,
    double value,
    Color color,
    ValueChanged<double> onChanged,
    double amount,
    NumberFormat currency,
  ) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  label,
                  style: TextStyle(fontWeight: FontWeight.w500, color: color),
                ),
              ],
            ),
            Text(
              '${value.round()}% (${currency.format(amount)})',
              style: TextStyle(fontWeight: FontWeight.w600, color: color),
            ),
          ],
        ),
        Slider(
          value: value,
          min: 0,
          max: 100,
          divisions: 100,
          activeColor: color,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildPreviewBar(
    BuildContext context,
    double totalIncome,
    NumberFormat currency,
    String householdId,
    WidgetRef ref,
  ) {
    if (totalIncome <= 0) return const SizedBox.shrink();
    final expenseAmt = totalIncome * (_pctExpense / 100);
    final savingAmt = totalIncome * (_pctSavings / 100);
    final investAmt = totalIncome * (_pctInvestment / 100);
    final personalAmt = totalIncome * (_pctPersonal / 100);
    final mine = parseCopInput(_incomeAController.text) ?? 0;
    final partnerIncome = parseCopInput(_incomeBController.text) ?? 0;

    final budgetsAsync = ref.watch(budgetsListProvider(householdId));

    return budgetsAsync.when(
      data: (budgets) {
        // The bar shows REAL household consumption of the month (Σ currentAmount),
        // which already arrives aggregated across BOTH members from the backend.
        // It is NOT split by myRatio/partnerRatio: those describe planned
        // contribution, not executed spend (R3). The colored top bar still shows
        // the plan per type (expenseAmt/savingAmt/investAmt = income × pct).
        // Personal is each person's own money, not household consumption, so it
        // stays out of Gastado vs Plan and Presupuestado vs Plan.
        final totalBudgeted = expenseAmt + savingAmt + investAmt;
        final summary = summarizeBudgetConsumption(
          budgets: budgets,
          totalBudgeted: totalBudgeted,
        );
        final consumedExpense = summary.consumedExpense;
        final consumedSaving = summary.consumedSaving;
        final consumedInvestment = summary.consumedInvestment;
        final totalConsumed = summary.totalConsumed;
        final remaining = summary.remaining;
        final isOverBudget = remaining < 0;
        final progress = summary.progress;

        // "Presupuestado vs Plan": PLANNED allocation (Σ monthlyQuota) vs the
        // FULL household caps — independent of the consumption summary above.
        final allocationSummary = summarizeBudgetAllocation(
          budgets: budgets,
          expensePlan: expenseAmt,
          savingPlan: savingAmt,
          investPlan: investAmt,
        );

        return AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Disponibilidad Mensual',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppSpacing.md),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppSpacing.sm),
                child: SizedBox(
                  height: 32,
                  child: Row(
                    children: [
                      if (_pctExpense > 0)
                        Expanded(
                          flex: _pctExpense.round(),
                          child: Container(
                            color: AppColors.expense,
                            child: Center(
                              child: Text(
                                currency.format(expenseAmt),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      if (_pctSavings > 0)
                        Expanded(
                          flex: _pctSavings.round(),
                          child: Container(
                            color: AppColors.savings,
                            child: Center(
                              child: Text(
                                currency.format(savingAmt),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      if (_pctInvestment > 0)
                        Expanded(
                          flex: _pctInvestment.round(),
                          child: Container(
                            color: AppColors.investment,
                            child: Center(
                              child: Text(
                                currency.format(investAmt),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      if (_pctPersonal > 0)
                        Expanded(
                          flex: _pctPersonal.round(),
                          child: Container(
                            color: AppColors.primary,
                            child: Center(
                              child: Text(
                                currency.format(personalAmt),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: isOverBudget
                      ? AppColors.expense.withValues(alpha: 0.1)
                      : AppColors.income.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(AppSpacing.sm),
                  border: Border.all(
                    color: isOverBudget ? AppColors.expense : AppColors.income,
                    width: 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isOverBudget
                              ? '⚠️ Te has pasado del plan'
                              : 'Gastado vs Plan',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: isOverBudget
                                ? AppColors.expense
                                : context.onSurface,
                          ),
                        ),
                        Text(
                          '${currency.format(totalConsumed)} / ${currency.format(totalBudgeted)}',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: isOverBudget
                                ? AppColors.expense
                                : context.onSurface,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppSpacing.xs),
                      child: LinearProgressIndicator(
                        value: progress.clamp(0.0, 1.0),
                        backgroundColor: isOverBudget
                            ? AppColors.expense.withValues(alpha: 0.2)
                            : AppColors.textMuted.withValues(alpha: 0.2),
                        valueColor: AlwaysStoppedAnimation<Color>(
                          isOverBudget
                              ? AppColors.expense
                              : progress >= 1.0
                              ? AppColors.income
                              : AppColors.primary,
                        ),
                        minHeight: 10,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${(progress * 100).toStringAsFixed(0)}% del plan gastado',
                          style: AppTypography.labelSmall,
                        ),
                        Text(
                          isOverBudget
                              ? '${currency.format(remaining.abs())} sobre el plan'
                              : '${currency.format(remaining)} disponible',
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            color: isOverBudget
                                ? AppColors.expense
                                : AppColors.income,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              _buildAllocationRow(allocationSummary, currency),
              const SizedBox(height: AppSpacing.md),
              PlanCategoryCard(
                label: 'Gastos',
                color: AppColors.expense,
                plan: expenseAmt,
                assigned: allocationSummary.allocatedExpense,
                spent: consumedExpense,
                format: currency,
                assignedOver: allocationSummary.isExpenseOver,
              ),
              PlanCategoryCard(
                label: 'Ahorro',
                color: AppColors.savings,
                plan: savingAmt,
                assigned: allocationSummary.allocatedSaving,
                spent: consumedSaving,
                format: currency,
                assignedOver: allocationSummary.isSavingOver,
              ),
              PlanCategoryCard(
                label: 'Inversión',
                color: AppColors.investment,
                plan: investAmt,
                assigned: allocationSummary.allocatedInvestment,
                spent: consumedInvestment,
                format: currency,
                assignedOver: allocationSummary.isInvestmentOver,
              ),
              HouseholdPersonalShare(
                percent: _pctPersonal.round(),
                mine: mine * _pctPersonal / 100,
                partner: partnerIncome * _pctPersonal / 100,
                format: currency,
              ),
            ],
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, s) => Text("Error: $e"),
    );
  }

  /// "Presupuestado vs Plan": a QUIET, TEXT-ONLY subordinate row placed below
  /// "Gastado vs Plan" (ADR-5). Never a new progress bar. Healthy state is
  /// NEUTRAL/MUTED (deliberately NOT income-green); alert tone is driven by
  /// `hasAnyCategoryOver` (ADR-6), independent of the consumption state above.
  /// Caps reflect the FULL household plan `(incomeA + incomeB) × pct` — never
  /// a per-member split (resolved decision #4).
  Widget _buildAllocationRow(
    BudgetAllocationSummary summary,
    NumberFormat currency,
  ) {
    final toneColor = summary.hasAnyCategoryOver
        ? AppColors.expense
        : AppColors.textSecondary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Presupuestado vs Plan',
              style: AppTypography.labelSmall.copyWith(color: toneColor),
            ),
            Text(
              '${currency.format(summary.totalAllocated)} / ${currency.format(summary.totalPlan)}',
              style: AppTypography.labelSmall.copyWith(
                color: toneColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          '${(summary.progress * 100).toStringAsFixed(0)}% del plan presupuestado',
          style: AppTypography.labelSmall.copyWith(color: toneColor),
        ),
      ],
    );
  }

  Widget _buildGoalsSection(
    BuildContext context,
    WidgetRef ref,
    String householdId,
  ) {
    final target = budgetsListProvider(householdId);
    final budgetsAsync = ref.watch(target);
    ref.listen<AsyncValue<List<Budget>>>(target, (_, next) {
      next.whenData(_acceptCanonicalBudgets);
    });

    final incomeA = parseCopInput(_incomeAController.text) ?? 0;
    final incomeB = parseCopInput(_incomeBController.text) ?? 0;
    final totalIncome = incomeA + incomeB;
    final splitRatio = totalIncome > 0 ? incomeA / totalIncome : 0.5;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Metas y Gastos',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            TextButton.icon(
              icon: const Icon(Icons.add_circle, size: 20),
              label: const Text('Agregar'),
              onPressed: () => _showAddGoalDialog(context, ref, householdId),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        budgetsAsync.when(
          data: (budgets) {
            if (budgets.isEmpty) {
              return AppCard(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Column(
                      children: [
                        Icon(
                          Icons.flag_outlined,
                          size: 48,
                          color: AppColors.textMuted,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Text(
                          'No hay metas configuradas',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }
            final displayedBudgets = _visibleBudgets(budgets);
            return Column(
              children: [
                if (_isReordering) ...[
                  const LinearProgressIndicator(),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'Guardando orden...',
                    style: AppTypography.captionSmall.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                IgnorePointer(
                  ignoring: _isReordering,
                  child: ReorderableListView(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    onReorder: (oldIndex, newIndex) => _startReorder(
                      householdId: householdId,
                      visibleBudgets: displayedBudgets,
                      oldIndex: oldIndex,
                      newIndex: newIndex,
                    ),
                    children: displayedBudgets.map((b) {
                      return Padding(
                        key: ValueKey('household-budget-${b.id}'),
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: BudgetCard(
                          budget: b,
                          currentAmount: b.currentAmount,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => BudgetHistoryScreen(budget: b),
                            ),
                          ),
                          onEdit: () =>
                              _showEditGoalDialog(context, ref, householdId, b),
                          onDelete: () => confirmDeleteBudget(
                            context,
                            ref,
                            b,
                            invalidateTarget: budgetsListProvider(householdId),
                          ),
                          splitRatio: splitRatio,
                          showSplit: true,
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, s) => Text("Error: $e"),
        ),
      ],
    );
  }

  void _showAddGoalDialog(
    BuildContext context,
    WidgetRef ref,
    String householdId,
  ) {
    _showGoalDialog(context, ref, householdId, null);
  }

  void _showEditGoalDialog(
    BuildContext context,
    WidgetRef ref,
    String householdId,
    Budget budget,
  ) {
    _showGoalDialog(context, ref, householdId, budget);
  }

  /// Household mirror of `PersonalBudgetTab._buildAllocationPreviewData`
  /// (design ADR-3): `planCapByType` uses the FULL household basis
  /// (`incomeA + incomeB`, already-in-scope instance fields), and
  /// `otherAllocatedByType` explicitly `ref.read`s
  /// `budgetsListProvider(householdId)` (state already fetched by the tab's
  /// own watch elsewhere) and folds it (minus `existing?.id`) per category.
  /// Returns `null` when that snapshot is still loading or errored
  /// (`.valueOrNull == null`) — the dialog must still open immediately in that
  /// case, with no preview (spec R12.3/R13).
  AllocationPreviewData? _buildAllocationPreviewData(
    WidgetRef ref,
    String householdId,
    Budget? existing,
  ) {
    // NOTE: `.value` rethrows the underlying error when the AsyncValue is an
    // AsyncError with no cached previous data — `.valueOrNull` is the
    // correct null-safe accessor for the loading/error degrade path here.
    final budgets = ref.read(budgetsListProvider(householdId)).valueOrNull;
    if (budgets == null) return null;

    final incomeA = parseCopInput(_incomeAController.text) ?? 0;
    final incomeB = parseCopInput(_incomeBController.text) ?? 0;
    final totalIncome = incomeA + incomeB;
    final planCapByType = <String, double>{
      'expense': totalIncome * (_pctExpense / 100),
      'saving': totalIncome * (_pctSavings / 100),
      'investment': totalIncome * (_pctInvestment / 100),
    };

    double otherAllocatedOf(String type) => budgets
        .where((b) => b.type == type && b.id != existing?.id)
        .fold<double>(0, (sum, b) => sum + b.monthlyQuota);
    final otherAllocatedByType = <String, double>{
      'expense': otherAllocatedOf('expense'),
      'saving': otherAllocatedOf('saving'),
      'investment': otherAllocatedOf('investment'),
    };

    return AllocationPreviewData(
      planCapByType: planCapByType,
      otherAllocatedByType: otherAllocatedByType,
    );
  }

  void _showGoalDialog(
    BuildContext context,
    WidgetRef ref,
    String householdId,
    Budget? existing,
  ) {
    final allocationPreview = _buildAllocationPreviewData(
      ref,
      householdId,
      existing,
    );
    showDialog(
      context: context,
      builder: (ctx) => BudgetFormDialog(
        existing: existing,
        allocationPreview: allocationPreview,
        onSubmit: (result) async {
          if (existing != null) {
            final updatedBudget = existing.copyWith(
              category: result.name,
              limitAmount: result.limitAmount,
              monthlyQuota: result.monthlyQuota,
              type: result.type,
              months: result.months,
              isRecurrent: result.isRecurrent,
              targetAmount: result.targetAmount,
            );
            // Hogar: updateBudget SIN householdId (comportamiento actual).
            await ref
                .read(budgetRepositoryProvider)
                .updateBudget(updatedBudget);
          } else {
            await ref
                .read(budgetRepositoryProvider)
                .createBudget(
                  category: result.name,
                  amount: result.limitAmount,
                  period: 'monthly',
                  type: result.type,
                  months: result.months,
                  isRecurrent: result.isRecurrent,
                  targetAmount: result.targetAmount,
                  householdId: householdId,
                );
          }
          ref.invalidate(budgetsListProvider(householdId));
          if (ctx.mounted) Navigator.pop(ctx);
        },
      ),
    );
  }
}
