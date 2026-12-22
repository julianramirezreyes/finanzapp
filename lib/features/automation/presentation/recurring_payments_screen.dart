import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'package:finanzapp_v2/core/invalidation/data_invalidator.dart';
import 'package:finanzapp_v2/features/automation/data/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_schedule.dart';
import 'package:finanzapp_v2/shared/format/cop_amount.dart';
import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/budgets/data/budgets_provider.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/household/data/household_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/shared/ui/widgets/empty_state.dart';
import 'package:finanzapp_v2/shared/ui/widgets/app_card.dart';
import 'package:finanzapp_v2/shared/ui/animations/fade_slide.dart';
import 'package:finanzapp_v2/shared/ui/dialogs/confirm_dialog.dart';

class RecurringPaymentsScreen extends ConsumerWidget {
  const RecurringPaymentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final paymentsAsync = ref.watch(allRecurringPaymentsProvider);
    final accountsAsync = ref.watch(accountsListProvider);
    final cards =
        ref.watch(creditCardsWithDebtProvider).valueOrNull ??
        const <Map<String, dynamic>>[];
    final currencyFormat = NumberFormat.currency(
      symbol: '\$',
      decimalDigits: 0,
      locale: 'es_CO',
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Pagos Automáticos')),
      body: paymentsAsync.when(
        data: (payments) {
          if (payments.isEmpty) {
            return EmptyState(
              icon: Icons.autorenew_outlined,
              title: 'Sin pagos automáticos',
              subtitle:
                  'Configura pagos recurrentes para automatizar tus finanzas',
              actionLabel: 'Agregar Pago',
              onAction: () async {
                final accounts = accountsAsync.valueOrNull ?? const [];
                await _openUpsertDialog(
                  context: context,
                  ref: ref,
                  accounts: accounts,
                  cards: cards,
                );
              },
            );
          }

          return ListView.builder(
            itemCount: payments.length,
            padding: scrollPaddingWithBottomInset(
              context,
              const EdgeInsets.all(AppSpacing.lg),
              fab: true,
            ),
            itemBuilder: (context, index) {
              final payment = payments[index];
              final isDue = !payment.nextExecutionDate.isAfter(DateTime.now());

              return FadeSlideTransition(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: AppCard(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(AppSpacing.sm),
                          decoration: BoxDecoration(
                            color: context.stateFill(
                              isDue ? AppColors.warning : AppColors.primary,
                            ),
                            borderRadius: BorderRadius.circular(
                              AppSpacing.buttonRadius,
                            ),
                          ),
                          child: Icon(
                            Icons.autorenew,
                            color: isDue
                                ? AppColors.warning
                                : AppColors.primary,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                payment.description.isEmpty
                                    ? payment.category
                                    : payment.description,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                'Próximo: ${DateFormat.yMMMd().format(payment.nextExecutionDate)} • ${_translateFrequency(payment.frequency)}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              if (payment.vaultCardId != null) ...[
                                const SizedBox(height: AppSpacing.xs),
                                Text(
                                  'Tarjeta: ${_cardTitle(cards, payment.vaultCardId!)}',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: AppColors.primary),
                                ),
                              ],
                              if (payment.budgetId != null &&
                                  payment.category.isNotEmpty &&
                                  payment.category != 'General') ...[
                                const SizedBox(height: AppSpacing.xs),
                                Text(
                                  'Presupuesto: ${payment.category}',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: AppColors.textSecondary,
                                      ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              currencyFormat.format(payment.amount),
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isDue
                                    ? context.stateFill(AppColors.income)
                                    : context.subtleFill(),
                                borderRadius: BorderRadius.circular(
                                  AppSpacing.xs,
                                ),
                              ),
                              child: Text(
                                isDue ? 'Vence' : 'Programado',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: isDue
                                          ? AppColors.income
                                          : AppColors.textSecondary,
                                    ),
                              ),
                            ),
                          ],
                        ),
                        PopupMenuButton<String>(
                          onSelected: (value) {
                            if (value == 'execute') {
                              _confirmExecution(context, ref, payment);
                            } else if (value == 'edit') {
                              final accounts =
                                  accountsAsync.valueOrNull ?? const [];
                              _openUpsertDialog(
                                context: context,
                                ref: ref,
                                accounts: accounts,
                                cards: cards,
                                existing: payment,
                              );
                            } else if (value == 'delete') {
                              _confirmDelete(context, ref, payment);
                            }
                          },
                          itemBuilder: (context) => [
                            if (isDue)
                              const PopupMenuItem(
                                value: 'execute',
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.play_arrow,
                                      size: 18,
                                      color: AppColors.income,
                                    ),
                                    SizedBox(width: 8),
                                    Text('Ejecutar'),
                                  ],
                                ),
                              ),
                            const PopupMenuItem(
                              value: 'edit',
                              child: Row(
                                children: [
                                  Icon(Icons.edit, size: 18),
                                  SizedBox(width: 8),
                                  Text('Editar'),
                                ],
                              ),
                            ),
                            const PopupMenuItem(
                              value: 'delete',
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.delete,
                                    size: 18,
                                    color: AppColors.expense,
                                  ),
                                  SizedBox(width: 8),
                                  Text(
                                    'Eliminar',
                                    style: TextStyle(color: AppColors.expense),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, stack) => Center(child: Text('Error: $err')),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () async {
          final accounts = accountsAsync.valueOrNull ?? const [];
          await _openUpsertDialog(
            context: context,
            ref: ref,
            accounts: accounts,
            cards: cards,
          );
        },
        child: const Icon(Icons.add),
      ),
    );
  }

  void _confirmExecution(
    BuildContext context,
    WidgetRef ref,
    RecurringPayment payment,
  ) async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Ejecutar Pago',
      message:
          '¿Confirmas el pago de ${payment.amount} para "${payment.description}"?',
      confirmText: 'Ejecutar',
      icon: Icons.play_arrow,
    );

    if (confirmed == true) {
      try {
        await ref.read(automationRepositoryProvider).executePayment(payment.id);
        // Executing a recurring payment posts a real transaction, so refresh the
        // full tx effect set (balances, history, budgets, snapshot). The two
        // automation lists are not part of any effect group, so keep invalidating
        // them explicitly here.
        invalidateAfterMutation(
          ref,
          scope: {
            DataMutation.txEffects,
            if (payment.vaultCardId != null) DataMutation.debtEffects,
          },
        );
        ref.invalidate(pendingPaymentsProvider);
        ref.invalidate(allRecurringPaymentsProvider);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Pago ejecutado exitosamente')),
          );
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Error: $e')));
        }
      }
    }
  }

  String _translateFrequency(String frequency) {
    switch (frequency) {
      case 'weekly':
        return 'Semanal';
      case 'yearly':
        return 'Anual';
      case 'monthly':
      default:
        return 'Mensual';
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    RecurringPayment payment,
  ) async {
    final confirmed = await DeleteConfirmDialog.show(
      context,
      itemName: payment.description.isEmpty
          ? payment.category
          : payment.description,
    );

    if (confirmed == true) {
      try {
        await ref.read(automationRepositoryProvider).deletePayment(payment.id);
        ref.invalidate(allRecurringPaymentsProvider);
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Error: $e')));
        }
      }
    }
  }

  Future<void> _openUpsertDialog({
    required BuildContext context,
    required WidgetRef ref,
    required List<Account> accounts,
    required List<Map<String, dynamic>> cards,
    RecurringPayment? existing,
  }) async {
    var sourceCards = cards;
    try {
      sourceCards = await ref.read(creditCardsWithDebtProvider.future);
    } catch (_) {
      // Keep the cards already on screen if the refresh fails.
    }
    if (!context.mounted) return;
    final sources = <_PaySource>[
      for (final account in accounts)
        _PaySource(
          key: 'a:${account.id}',
          accountId: account.id,
          label: account.name,
        ),
      for (final card in sourceCards)
        _PaySource(
          key: 'c:${card['id']}',
          accountId: card['account_id'] as String,
          cardId: card['id'] as String,
          label: '${card['title']} · Tarjeta',
        ),
    ];
    if (existing?.vaultCardId != null &&
        !sources.any((s) => s.cardId == existing!.vaultCardId)) {
      sources.add(
        _PaySource(
          key: 'c:${existing!.vaultCardId}',
          accountId: existing.accountId,
          cardId: existing.vaultCardId,
          label: 'Tarjeta',
        ),
      );
    }
    if (sources.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Crea una cuenta primero.')));
      return;
    }

    final isEditing = existing != null;
    var sourceKey = existing?.vaultCardId != null
        ? 'c:${existing!.vaultCardId}'
        : 'a:${existing?.accountId ?? sources.first.accountId}';
    if (!sources.any((s) => s.key == sourceKey)) {
      sourceKey = sources.first.key;
    }
    String contextValue = existing?.context ?? 'personal';
    String? householdId = existing?.householdId;
    String? budgetId = existing?.budgetId;
    String category = existing?.category ?? 'General';
    String description = existing?.description ?? '';
    String frequency = existing?.frequency ?? 'monthly';
    bool isAutoConfirm = existing?.isAutoConfirm ?? false;
    bool isActive = existing?.isActive ?? true;
    double amount = existing?.amount ?? 0;
    DateTime startDate = existing?.startDate ?? bogotaToday();
    final anchor = existing?.nextExecutionDate ?? bogotaToday();
    final initialSchedule = RecurringSchedule.fromDate(anchor);
    var monthDay = initialSchedule.monthDay;
    var weekday = initialSchedule.weekday;
    var yearMonth = initialSchedule.yearMonth;
    var yearDay = initialSchedule.yearDay;
    var saving = false;
    final amountController = TextEditingController(
      text: amount == 0 ? '' : formatCopValue(amount),
    );

    final formKey = GlobalKey<FormState>();

    try {
      await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isEditing ? 'Editar Pago' : 'Nuevo Pago'),
        content: StatefulBuilder(
          builder: (ctx, setState) => Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: contextValue,
                    decoration: const InputDecoration(labelText: 'Contexto'),
                    items: const [
                      DropdownMenuItem(
                        value: 'personal',
                        child: Text('Personal'),
                      ),
                      DropdownMenuItem(
                        value: 'household',
                        child: Text('Hogar'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() {
                        contextValue = v;
                        budgetId = null;
                        category = 'General';
                        householdId = null;
                      });
                    },
                  ),
                  const SizedBox(height: AppSpacing.md),
                  _BudgetPicker(
                    contextValue: contextValue,
                    budgetId: budgetId,
                    onChanged: (id, name) {
                      setState(() {
                        budgetId = id;
                        category = name ?? 'General';
                      });
                    },
                  ),
                  const SizedBox(height: AppSpacing.md),
                  DropdownButtonFormField<String>(
                    key: ValueKey(sourceKey),
                    initialValue: sourceKey,
                    decoration: const InputDecoration(labelText: 'Cuenta'),
                    items: [
                      for (final source in sources)
                        DropdownMenuItem(
                          value: source.key,
                          child: Text(source.label),
                        ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => sourceKey = v);
                    },
                  ),
                  if (sources.firstWhere((s) => s.key == sourceKey).cardId !=
                      null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'No descuenta el banco. El monto queda como deuda de la tarjeta.',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  TextFormField(
                    initialValue: description,
                    decoration: const InputDecoration(labelText: 'Descripción'),
                    onChanged: (v) => description = v,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  TextFormField(
                    controller: amountController,
                    decoration: const InputDecoration(labelText: 'Monto'),
                    keyboardType: TextInputType.number,
                    inputFormatters: const [CopAmountFormatter()],
                    validator: (v) {
                      final parsed = parseCopInput(v ?? '');
                      if (parsed == null || parsed <= 0) {
                        return 'Monto inválido';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: AppSpacing.md),
                  DropdownButtonFormField<String>(
                    initialValue: frequency,
                    decoration: const InputDecoration(labelText: 'Frecuencia'),
                    items: const [
                      DropdownMenuItem(
                        value: 'monthly',
                        child: Text('Mensual'),
                      ),
                      DropdownMenuItem(value: 'weekly', child: Text('Semanal')),
                      DropdownMenuItem(value: 'yearly', child: Text('Anual')),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => frequency = v);
                    },
                  ),
                  const SizedBox(height: AppSpacing.md),
                  ..._scheduleFields(
                    frequency: frequency,
                    monthDay: monthDay,
                    weekday: weekday,
                    yearMonth: yearMonth,
                    yearDay: yearDay,
                    onMonthDay: (value) => setState(() => monthDay = value),
                    onWeekday: (value) => setState(() => weekday = value),
                    onYearMonth: (value) => setState(() {
                      yearMonth = value;
                      final maxDay = daysInMonth(bogotaToday().year, value);
                      if (yearDay > maxDay) yearDay = maxDay;
                    }),
                    onYearDay: (value) => setState(() => yearDay = value),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  SwitchListTile(
                    title: const Text('Activo'),
                    value: isActive,
                    onChanged: (v) => setState(() => isActive = v),
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: saving
                ? null
                : () async {
                    if (saving) return;
                    final navigator = Navigator.of(ctx);
                    if (!formKey.currentState!.validate()) return;
                    saving = true;

                    try {
                      if (contextValue == 'household') {
                        final household = await ref.read(
                          householdProvider.future,
                        );
                        if (household == null || household.status != 'active') {
                          throw Exception('Debes tener un hogar configurado');
                        }
                        householdId = household.id;
                      } else {
                        householdId = null;
                      }
                      if (budgetId != null) {
                        final budgets = await ref.read(
                          budgetsListProvider(householdId).future,
                        );
                        final match = budgets.where((b) => b.id == budgetId);
                        if (match.isEmpty) {
                          budgetId = null;
                          if (category.trim().isEmpty) category = 'General';
                        } else {
                          category = match.first.category;
                        }
                      }
                      if (category.trim().isEmpty) category = 'General';

                      final schedule = RecurringSchedule(
                        monthDay: monthDay,
                        weekday: weekday,
                        yearMonth: yearMonth,
                        yearDay: yearDay,
                      );
                      final nextDate = resolveNextExecution(
                        frequency: frequency,
                        schedule: schedule,
                        today: bogotaToday(),
                        existingNext: existing?.nextExecutionDate,
                        previousFrequency: existing?.frequency,
                      );
                      if (!isEditing) startDate = nextDate;
                      amount = parseCopInput(amountController.text) ?? 0;

                      final source = sources.firstWhere(
                        (s) => s.key == sourceKey,
                      );
                      final payload = RecurringPayment(
                        id: existing?.id ?? '',
                        accountId: source.accountId,
                        vaultCardId: source.cardId,
                        context: contextValue,
                        householdId: householdId,
                        budgetId: budgetId,
                        category: category,
                        description: description,
                        amount: amount,
                        frequency: frequency,
                        startDate: startDate,
                        nextExecutionDate: nextDate,
                        isAutoConfirm: isAutoConfirm,
                        isActive: isActive,
                      );

                      if (isEditing) {
                        await ref
                            .read(automationRepositoryProvider)
                            .updatePayment(payload);
                      } else {
                        await ref
                            .read(automationRepositoryProvider)
                            .createPayment(payload);
                      }
                    } catch (e) {
                      saving = false;
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(
                          ctx,
                        ).showSnackBar(SnackBar(content: Text('Error: $e')));
                      }
                      return;
                    }

                    navigator.pop();
                    ref.invalidate(allRecurringPaymentsProvider);
                  },
            child: Text(isEditing ? 'Guardar' : 'Crear'),
          ),
        ],
      ),
    );
    } finally {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        amountController.dispose();
      });
    }
  }
}

List<Widget> _scheduleFields({
  required String frequency,
  required int monthDay,
  required int weekday,
  required int yearMonth,
  required int yearDay,
  required ValueChanged<int> onMonthDay,
  required ValueChanged<int> onWeekday,
  required ValueChanged<int> onYearMonth,
  required ValueChanged<int> onYearDay,
}) {
  final schedule = RecurringSchedule(
    monthDay: monthDay,
    weekday: weekday,
    yearMonth: yearMonth,
    yearDay: yearDay,
  );
  final next = nextRecurringDate(
    frequency: frequency,
    schedule: schedule,
    today: bogotaToday(),
  );
  final maxYearDay = daysInMonth(bogotaToday().year, yearMonth);
  return [
    if (frequency == 'weekly')
      DropdownButtonFormField<int>(
        key: ValueKey('weekday-$weekday'),
        initialValue: weekday,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Día de la semana'),
        items: const [
          DropdownMenuItem(value: DateTime.monday, child: Text('Lunes')),
          DropdownMenuItem(value: DateTime.tuesday, child: Text('Martes')),
          DropdownMenuItem(value: DateTime.wednesday, child: Text('Miércoles')),
          DropdownMenuItem(value: DateTime.thursday, child: Text('Jueves')),
          DropdownMenuItem(value: DateTime.friday, child: Text('Viernes')),
          DropdownMenuItem(value: DateTime.saturday, child: Text('Sábado')),
          DropdownMenuItem(value: DateTime.sunday, child: Text('Domingo')),
        ],
        onChanged: (value) {
          if (value != null) onWeekday(value);
        },
      )
    else if (frequency == 'yearly') ...[
      DropdownButtonFormField<int>(
        key: ValueKey('year-month-$yearMonth'),
        initialValue: yearMonth,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Mes'),
        items: [
          for (var month = 1; month <= 12; month++)
            DropdownMenuItem(value: month, child: Text(_monthName(month))),
        ],
        onChanged: (value) {
          if (value != null) onYearMonth(value);
        },
      ),
      const SizedBox(height: AppSpacing.md),
      DropdownButtonFormField<int>(
        key: ValueKey('year-day-$yearMonth-$yearDay'),
        initialValue: yearDay.clamp(1, maxYearDay),
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Día'),
        items: [
          for (var day = 1; day <= maxYearDay; day++)
            DropdownMenuItem(value: day, child: Text('$day')),
        ],
        onChanged: (value) {
          if (value != null) onYearDay(value);
        },
      ),
    ] else
      DropdownButtonFormField<int>(
        key: ValueKey('month-day-$monthDay'),
        initialValue: monthDay,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Día del mes'),
        items: [
          for (var day = 1; day <= 31; day++)
            DropdownMenuItem(value: day, child: Text('$day')),
        ],
        onChanged: (value) {
          if (value != null) onMonthDay(value);
        },
      ),
    const SizedBox(height: AppSpacing.sm),
    Text(
      'Próximo cobro: ${next.day} de ${_monthName(next.month).toLowerCase()}.',
      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
    ),
  ];
}

String _monthName(int month) {
  const names = [
    'Enero',
    'Febrero',
    'Marzo',
    'Abril',
    'Mayo',
    'Junio',
    'Julio',
    'Agosto',
    'Septiembre',
    'Octubre',
    'Noviembre',
    'Diciembre',
  ];
  return names[month.clamp(1, 12) - 1];
}

String _cardTitle(List<Map<String, dynamic>> cards, String cardId) {
  for (final card in cards) {
    if (card['id'] == cardId) return card['title'] as String? ?? 'Tarjeta';
  }
  return 'Tarjeta';
}

class _BudgetPicker extends ConsumerWidget {
  const _BudgetPicker({
    required this.contextValue,
    required this.budgetId,
    required this.onChanged,
  });

  final String contextValue;
  final String? budgetId;
  final void Function(String? id, String? category) onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final household = ref.watch(householdProvider).valueOrNull;
    final householdReady = household != null && household.status == 'active';
    if (contextValue == 'household' && !householdReady) {
      final waiting = ref.watch(householdProvider).isLoading;
      return waiting
          ? const LinearProgressIndicator()
          : Text(
              'Configura un hogar activo para ver sus metas.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
            );
    }

    final targetId = contextValue == 'household' ? household!.id : null;
    final budgetsAsync = ref.watch(budgetsListProvider(targetId));
    return budgetsAsync.when(
      loading: () => const LinearProgressIndicator(),
      error: (error, _) => Text(
        'No se pudieron cargar los presupuestos',
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: AppColors.expense),
      ),
      data: (budgets) {
        final known = budgets.any((b) => b.id == budgetId);
        final selected = known ? budgetId! : 'none';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<String>(
              key: ValueKey('budget-$contextValue-$selected'),
              initialValue: selected,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Presupuesto'),
              items: [
                const DropdownMenuItem(
                  value: 'none',
                  child: Text('Sin asignar'),
                ),
                for (final budget in budgets)
                  DropdownMenuItem(
                    value: budget.id,
                    child: Text(_budgetLabel(budget)),
                  ),
              ],
              onChanged: (value) {
                if (value == null || value == 'none') {
                  onChanged(null, null);
                  return;
                }
                final budget = budgets.firstWhere((b) => b.id == value);
                onChanged(budget.id, budget.category);
              },
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              budgets.isEmpty
                  ? 'No hay metas ni gastos fijos en este contexto.'
                  : 'Cada ejecución carga el gasto en esta meta o gasto fijo.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
            ),
          ],
        );
      },
    );
  }
}

String _budgetLabel(Budget budget) {
  final kind = budget.isRecurrent ? 'Fijo' : 'Meta';
  return '$kind · ${budget.category}';
}

class _PaySource {
  const _PaySource({
    required this.key,
    required this.accountId,
    required this.label,
    this.cardId,
  });

  final String key;
  final String accountId;
  final String? cardId;
  final String label;
}
