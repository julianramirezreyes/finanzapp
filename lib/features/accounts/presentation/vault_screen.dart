import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'dart:convert';
import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/invalidation/data_invalidator.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/balance_adjustment.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';
import 'package:finanzapp_v2/features/accounts/presentation/adjust_balance_sheet.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/shared/format/cop_amount.dart';
import 'package:finanzapp_v2/features/accounts/presentation/pay_debt_dialog.dart';
import 'package:finanzapp_v2/features/bank_movements/presentation/widgets/bank_movements_preview_section.dart';
import 'package:finanzapp_v2/features/transactions/data/pay_credit_card_provider.dart';
import 'package:finanzapp_v2/features/dashboard/data/dashboard_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/shared/ui/widgets/vault_empty_state.dart';
import 'package:finanzapp_v2/shared/ui/widgets/app_card.dart';
import 'package:finanzapp_v2/shared/ui/widgets/branded_vault_header.dart';
import 'package:finanzapp_v2/shared/ui/widgets/branded_screen_background.dart';
import 'package:finanzapp_v2/shared/ui/animations/fade_slide.dart';
import 'package:intl/intl.dart';

class VaultScreen extends ConsumerStatefulWidget {
  final String accountId;
  final String accountName;

  /// Tipo de la cuenta (savings/checking/cash/credit/investment). Opcional: si
  /// no se pasa (p.ej. navegación por go_router), se resuelve vía
  /// `accountsListProvider` por `accountId`.
  final String? accountType;

  /// Saldo de la cuenta. Opcional: si no se pasa, se resuelve vía
  /// `accountsListProvider` por `accountId`. Si no hay dato, el header omite el
  /// total (lo soporta como null).
  final double? accountBalance;

  const VaultScreen({
    super.key,
    required this.accountId,
    required this.accountName,
    this.accountType,
    this.accountBalance,
  });

  @override
  ConsumerState<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends ConsumerState<VaultScreen> {
  List<String>? _savedOrder;

  String get _orderKey => 'vault_order_${widget.accountId}';

  @override
  void initState() {
    super.initState();
    _loadOrder();
  }

  Future<void> _loadOrder() async {
    final prefs = await SharedPreferences.getInstance();
    final ids = prefs.getStringList(_orderKey);
    if (!mounted) return;
    setState(() {
      _savedOrder = ids;
    });
  }

  Future<void> _saveOrder(List<dynamic> items) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = items.map((item) => item.id as String).toList();
    await prefs.setStringList(_orderKey, ids);
    if (!mounted) return;
    setState(() {
      _savedOrder = ids;
    });
  }

  void _showAddItemDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => _VaultItemDialog(accountId: widget.accountId),
    );
  }

  List<dynamic> _applySavedOrder(List<dynamic> items) {
    final order = _savedOrder;
    if (order == null || order.isEmpty) return items;

    final byId = <String, dynamic>{
      for (final item in items) item.id as String: item,
    };
    final ordered = <dynamic>[];
    for (final id in order) {
      final item = byId.remove(id);
      if (item != null) ordered.add(item);
    }
    ordered.addAll(byId.values);
    return ordered;
  }

  /// Mapea el tipo crudo de la cuenta a una etiqueta legible (mismo criterio
  /// que `AccountWithPocketsTile._typeLabel`). Devuelve null si no hay tipo.
  String? _typeLabel(String? type) {
    if (type == null || type.isEmpty) return null;
    switch (type.toLowerCase()) {
      case 'cash':
        return 'Efectivo';
      case 'savings':
        return 'Ahorros';
      case 'checking':
        return 'Corriente';
      case 'credit':
        return 'Crédito';
      case 'investment':
        return 'Inversión';
      default:
        return type;
    }
  }

  /// Resuelve (tipo, balance) de la cuenta. Prioriza los params explícitos
  /// (vía Navigator.push desde accounts_screen, ruta limpia sin fetch extra) y,
  /// si faltan, cae a un lookup por `accountId` en `accountsListProvider`
  /// (cubre la navegación por go_router que solo lleva el nombre). Si nada
  /// resuelve, devuelve nulls y el header degrada (subtítulo sin tipo / sin
  /// total) sin romper.
  ({String? type, double? balance}) _resolveAccountMeta() {
    var type = widget.accountType;
    var balance = widget.accountBalance;

    // Siempre se observa la lista de cuentas: el saldo pasado por parámetro es
    // una foto del momento de navegar, y tras un movimiento (p. ej. "Ajustar
    // saldo") el header debe reflejar el saldo actualizado.
    final accountsAsync = ref.watch(accountsListProvider);
    final account = accountsAsync.maybeWhen(
      data: (accounts) {
        for (final a in accounts) {
          if (a.id == widget.accountId) return a;
        }
        return null;
      },
      orElse: () => null,
    );
    if (account != null) {
      type ??= account.type;
      // El valor vivo manda sobre el parámetro inicial.
      balance = account.balance;
    }

    return (type: type, balance: balance);
  }

  @override
  Widget build(BuildContext context) {
    final itemsAsync = ref.watch(vaultItemsProvider(widget.accountId));
    final debtAsync = ref.watch(vaultDebtSummaryProvider(widget.accountId));
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final meta = _resolveAccountMeta();
    final typeLabel = _typeLabel(meta.type);
    final subtitle = typeLabel != null ? 'Bóveda · $typeLabel' : 'Bóveda';
    // En cuentas de inversión los "bolsillos" se presentan como "Inversiones"
    // (mismo backend de bolsillos, solo cambian textos e iconos).
    final copy = PocketSectionCopy.forAccountType(meta.type);
    final currency = NumberFormat.currency(
      symbol: '\$',
      decimalDigits: 0,
      locale: 'es_CO',
    );
    final total = meta.balance != null ? currency.format(meta.balance) : null;

    final body = itemsAsync.when(
      data: (items) {
        final creditCards = items
            .where((i) => i.isCard && i.cardType == 'credit')
            .toList();
        final hasCreditCards = creditCards.isNotEmpty;

        if (items.isEmpty) {
          return SingleChildScrollView(
            padding: scrollPaddingWithBottomInset(
              context,
              const EdgeInsets.all(AppSpacing.lg),
              fab: true,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Bolsillos / Inversiones también con la bóveda vacía (p. ej.
                // Trii o Pibank sin tarjetas ni cuentas vinculadas).
                _buildPocketsSection(context, copy),
                const SizedBox(height: AppSpacing.lg),
                const Divider(),
                const SizedBox(height: AppSpacing.md),

                if (hasCreditCards) _buildDebtPanel(debtAsync, isDark),
                // Estado vacío con la marca de agua tenue de la entidad detrás
                // (solo aquí, NUNCA cuando la bóveda tiene ítems).
                SizedBox(
                  height: AppSpacing.emptyStateMinHeight,
                  child: VaultEmptyState(
                    accountName: widget.accountName,
                    onAddItem: () => _showAddItemDialog(context),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                _buildMovementsSection(),
              ],
            ),
          );
        }

        final orderedItems = _applySavedOrder(items);

        return SingleChildScrollView(
          padding: scrollPaddingWithBottomInset(
            context,
            const EdgeInsets.all(AppSpacing.lg),
            fab: true,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildPocketsSection(context, copy),

              const SizedBox(height: AppSpacing.lg),
              const Divider(),
              const SizedBox(height: AppSpacing.md),

              if (hasCreditCards) _buildDebtPanel(debtAsync, isDark),

              const SizedBox(height: AppSpacing.lg),
              Text(
                'Tarjetas y Cuentas',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: context.onSurface,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),

              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: orderedItems.length,
                onReorder: (oldIndex, newIndex) {
                  if (oldIndex < newIndex) {
                    newIndex -= 1;
                  }
                  final reordered = List<dynamic>.from(orderedItems);
                  final item = reordered.removeAt(oldIndex);
                  reordered.insert(newIndex, item);
                  _saveOrder(reordered);
                },
                itemBuilder: (context, index) {
                  final item = orderedItems[index];
                  return FadeSlideTransition(
                    key: ValueKey(item.id),
                    index: index,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.md),
                      child: _VaultItemCard(
                        item: item,
                        accountId: widget.accountId,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: AppSpacing.lg),
              const Divider(),
              const SizedBox(height: AppSpacing.md),
              _buildMovementsSection(),
            ],
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, s) => Center(child: Text("Error: $e")),
    );

    return Scaffold(
      body: Column(
        children: [
          // Hero de marca FIJO arriba (reemplaza el AppBar plano). Respeta el
          // SafeArea superior internamente y NO scrollea con el contenido.
          BrandedVaultHeader(
            name: widget.accountName,
            subtitle: subtitle,
            total: total,
            onBack: () => Navigator.of(context).maybePop(),
            trailing: meta.balance == null
                ? null
                : _AdjustBalanceButton(
                    onPressed: () => _openAdjustBalance(meta.balance!),
                  ),
          ),
          // Body con wash de marca SIN watermark (showLogo:false) para no
          // duplicar la marca de agua que ya trae el header.
          Expanded(
            child: BrandedScreenBackground(
              name: widget.accountName,
              showLogo: false,
              child: body,
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showAddItemDialog(context),
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _buildDebtPanel(
    AsyncValue<List<Map<String, dynamic>>> debtAsync,
    bool isDark,
  ) {
    final currency = NumberFormat.currency(symbol: '\$', decimalDigits: 0);

    return debtAsync.when(
      data: (debtList) {
        if (debtList.isEmpty) {
          return const SizedBox.shrink();
        }

        final totalDebt = debtList.fold<double>(
          0,
          (sum, d) => sum + ((d['total_debt'] as num?)?.toDouble() ?? 0),
        );
        final monthDebt = debtList.fold<double>(
          0,
          (sum, d) => sum + ((d['month_debt'] as num?)?.toDouble() ?? 0),
        );

        return Container(
          padding: const EdgeInsets.all(AppSpacing.lg),
          decoration: BoxDecoration(
            color: isDark ? AppColors.surfaceDark : AppColors.surfaceLight,
            borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
            border: Border.all(color: AppColors.warning.withValues(alpha: 0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.credit_card, color: AppColors.warning),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    'Resumen de Deuda',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _buildDebtItem(
                    'Deuda Total',
                    currency.format(totalDebt),
                    AppColors.warning,
                  ),
                  _buildDebtItem(
                    'Este Mes',
                    currency.format(monthDebt),
                    AppColors.info,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              const Divider(),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Por Tarjeta',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              ...debtList.map((debt) {
                final vaultCardId = debt['vault_card_id'] as String?;
                final cardTitle = debt['card_title'] as String? ?? 'Unknown';
                final cardDebt = (debt['total_debt'] as num?)?.toDouble() ?? 0;
                final cardMonthDebt =
                    (debt['month_debt'] as num?)?.toDouble() ?? 0;
                final cutoffDays = debt['cutoff_days'] as List<dynamic>? ?? [];
                final daysUntilCutoff = debt['days_until_cutoff'] as int? ?? 0;
                final installments = debt['installments'] as int? ?? 1;

                return Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              cardTitle,
                              style: TextStyle(
                                fontWeight: FontWeight.w500,
                                color: isDark
                                    ? Colors.white
                                    : AppColors.textPrimary,
                              ),
                            ),
                            if (installments > 1)
                              Text(
                                '$installments cuotas',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: AppColors.info,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            currency.format(cardDebt),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: AppColors.warning,
                            ),
                          ),
                          Text(
                            'Mes: ${currency.format(cardMonthDebt)}',
                            style: TextStyle(
                              fontSize: 10,
                              color: AppColors.info,
                            ),
                          ),
                          if (cutoffDays.isNotEmpty)
                            Text(
                              '$daysUntilCutoff días',
                              style: TextStyle(
                                fontSize: 10,
                                color: daysUntilCutoff < 5
                                    ? AppColors.expense
                                    : AppColors.textMuted,
                              ),
                            ),
                        ],
                      ),
                      if (vaultCardId != null && cardDebt > 0) ...[
                        const SizedBox(width: AppSpacing.md),
                        TextButton.icon(
                          onPressed: () => _payDebt(
                            vaultCardId: vaultCardId,
                            cardTitle: cardTitle,
                            cardDebt: cardDebt,
                          ),
                          icon: const Icon(
                            Icons.payments_outlined,
                            size: AppSpacing.iconSizeSmall,
                          ),
                          label: const Text('Pagar'),
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.primary,
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.md,
                              vertical: AppSpacing.xs,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              }),
            ],
          ),
        );
      },
      loading: () => const Center(child: LinearProgressIndicator()),
      error: (_, _) => const SizedBox.shrink(),
    );
  }

  Widget _buildDebtItem(String label, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
        Text(
          value,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
      ],
    );
  }

  Future<void> _openAdjustBalance(double currentBalance) async {
    final pockets = ref.read(pocketsProvider(widget.accountId)).valueOrNull;
    final pocketsTotal =
        pockets?.fold<double>(0, (sum, p) => sum + p.balance) ?? 0;
    final result = await showAdjustBalanceSheet(
      context,
      accountId: widget.accountId,
      accountName: widget.accountName,
      currentBalance: currentBalance,
      pocketsTotal: pocketsTotal,
      isInvestment: _resolveAccountMeta().type?.toLowerCase() == 'investment',
    );
    if (result == null || !mounted) return;
    final sign = result.kind == BalanceAdjustmentKind.income ? '+' : '-';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Saldo ajustado a ${formatAdjustmentMoney(result.targetBalance)} '
          '($sign${formatAdjustmentMoney(result.amount)})',
        ),
      ),
    );
  }

  Widget _buildMovementsSection() {
    return BankMovementsPreviewSection(
      accountId: widget.accountId,
      accountName: widget.accountName,
    );
  }

  Widget _buildPocketsSection(BuildContext context, PocketSectionCopy copy) {
    final pocketsAsync = ref.watch(pocketsProvider(widget.accountId));
    final currency = NumberFormat.currency(symbol: '\$', decimalDigits: 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              copy.sectionTitle,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: context.onSurface,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.add_circle, color: AppColors.income),
              tooltip: copy.createTitle,
              onPressed: () => _showCreatePocketDialog(context, copy),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        pocketsAsync.when(
          data: (pockets) {
            if (pockets.isEmpty) {
              return Container(
                padding: const EdgeInsets.all(AppSpacing.lg),
                decoration: BoxDecoration(
                  color: context.surface,
                  borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
                ),
                child: Row(
                  children: [
                    Icon(copy.emptyIcon, color: AppColors.textMuted),
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      copy.emptyText,
                      style: TextStyle(color: AppColors.textMuted),
                    ),
                  ],
                ),
              );
            }
            return Column(
              children: pockets.map((pocket) {
                return Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                    horizontalTitleGap: AppSpacing.sm,
                    minLeadingWidth: 40,
                    leading: CircleAvatar(
                      backgroundColor: context.stateFill(AppColors.info),
                      child: Icon(
                        copy.itemIcon,
                        color: AppColors.info,
                        size: 20,
                      ),
                    ),
                    title: Text(
                      pocket.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(currency.format(pocket.balance)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _PocketActionButton(
                          icon: Icons.edit,
                          iconSize: 20,
                          color: AppColors.textMuted,
                          onPressed: () =>
                              _showEditPocketDialog(context, pocket, copy),
                          tooltip: 'Editar',
                        ),
                        _PocketActionButton(
                          icon: Icons.delete_outline,
                          iconSize: 20,
                          color: AppColors.expense,
                          onPressed: () => _confirmDeletePocket(
                            context,
                            pocket.id,
                            pocket.name,
                            copy,
                          ),
                          tooltip: 'Eliminar',
                        ),
                        _PocketActionButton(
                          icon: Icons.add_circle_outline,
                          color: AppColors.income,
                          onPressed: () => _showAmountDialog(
                            context,
                            pocket.id,
                            pocket.name,
                            true,
                            copy,
                          ),
                          tooltip: 'Agregar',
                        ),
                        _PocketActionButton(
                          icon: Icons.remove_circle_outline,
                          color: AppColors.expense,
                          onPressed: () => _showAmountDialog(
                            context,
                            pocket.id,
                            pocket.name,
                            false,
                            copy,
                          ),
                          tooltip: copy.isInvestment ? 'Retirar' : 'Sacar',
                        ),
                      ],
                    ),
                    onLongPress: () => _confirmDeletePocket(
                      context,
                      pocket.id,
                      pocket.name,
                      copy,
                    ),
                  ),
                );
              }).toList(),
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Text('Error: $e'),
        ),
      ],
    );
  }

  void _showCreatePocketDialog(BuildContext context, PocketSectionCopy copy) {
    final nameController = TextEditingController();
    final balanceController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(copy.createTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Nombre',
                hintText: copy.nameHint,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: balanceController,
              decoration: const InputDecoration(
                labelText: 'Saldo inicial',
                prefixText: '\$ ',
              ),
              keyboardType: TextInputType.number,
              inputFormatters: const [CopAmountFormatter()],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () async {
              final name = nameController.text.trim();
              final balance = parseCopInput(balanceController.text) ?? 0;
              if (name.isEmpty) return;

              try {
                await ref
                    .read(pocketRepositoryProvider)
                    .createPocket(widget.accountId, name, balance);
                ref.invalidate(pocketsProvider(widget.accountId));
                // Desde la migración 061, el saldo inicial se descuenta del
                // disponible de la cuenta: refrescar el saldo del header y el
                // dashboard.
                ref.invalidate(accountsListProvider);
                ref.invalidate(dashboardProvider);
                if (!context.mounted) return;
                Navigator.pop(context);
              } catch (e) {
                if (!context.mounted) return;
                // Los errores del servidor (p. ej. FZ400 'Saldo insuficiente
                // en la cuenta') ya traen un mensaje en español.
                final message = e is DataFailure ? e.message : 'Error: $e';
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(message)));
              }
            },
            child: const Text('Crear'),
          ),
        ],
      ),
    );
  }

  void _showAmountDialog(
    BuildContext context,
    String pocketId,
    String pocketName,
    bool isDeposit,
    PocketSectionCopy copy,
  ) {
    final amountController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(copy.amountTitle(isDeposit: isDeposit, name: pocketName)),
        content: TextField(
          controller: amountController,
          decoration: const InputDecoration(
            labelText: 'Monto',
            prefixText: '\$ ',
          ),
          keyboardType: TextInputType.number,
          inputFormatters: const [CopAmountFormatter()],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () async {
              final amount = parseCopInput(amountController.text);
              if (amount == null || amount <= 0) return;

              try {
                if (isDeposit) {
                  await ref
                      .read(pocketRepositoryProvider)
                      .deposit(widget.accountId, pocketId, amount);
                } else {
                  await ref
                      .read(pocketRepositoryProvider)
                      .withdraw(widget.accountId, pocketId, amount);
                }
                ref.invalidate(pocketsProvider(widget.accountId));
                ref.invalidate(accountsListProvider);
                ref.invalidate(dashboardProvider);
                if (!context.mounted) return;
                Navigator.pop(context);
              } catch (e) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text('Error: $e')));
              }
            },
            child: const Text('Aceptar'),
          ),
        ],
      ),
    );
  }

  void _showEditPocketDialog(
    BuildContext context,
    Pocket pocket,
    PocketSectionCopy copy,
  ) {
    final nameController = TextEditingController(text: pocket.name);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(copy.editTitle),
        content: TextField(
          controller: nameController,
          decoration: InputDecoration(
            labelText: 'Nombre',
            hintText: copy.editNameHint,
          ),
          textCapitalization: TextCapitalization.words,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () async {
              final newName = nameController.text.trim();
              if (newName.isEmpty) return;

              try {
                await ref
                    .read(pocketRepositoryProvider)
                    .updatePocket(widget.accountId, pocket.id, newName);
                ref.invalidate(pocketsProvider(widget.accountId));
                if (!context.mounted) return;
                Navigator.pop(context);
              } catch (e) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text('Error: $e')));
              }
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
  }

  void _confirmDeletePocket(
    BuildContext context,
    String pocketId,
    String pocketName,
    PocketSectionCopy copy,
  ) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(copy.deleteTitle),
        content: Text(copy.deleteMessage(pocketName)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense),
            onPressed: () async {
              try {
                await ref
                    .read(pocketRepositoryProvider)
                    .deletePocket(widget.accountId, pocketId);
                ref.invalidate(pocketsProvider(widget.accountId));
                // Al eliminar, el saldo del bolsillo/inversión vuelve a la
                // cuenta: refrescar el saldo del header y el dashboard.
                ref.invalidate(accountsListProvider);
                ref.invalidate(dashboardProvider);
                if (!context.mounted) return;
                Navigator.pop(context);
              } catch (e) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text('Error: $e')));
              }
            },
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
  }

  Future<void> _payDebt({
    required String vaultCardId,
    required String cardTitle,
    required double cardDebt,
  }) async {
    final paid = await showDialog<bool>(
      context: context,
      builder: (_) => PayDebtDialog(
        vaultCardId: vaultCardId,
        cardTitle: cardTitle,
        cardDebt: cardDebt,
      ),
    );

    if (paid == true) {
      // Refresh the OWNER account's debt summary + vault items (keyed by
      // widget.accountId, the account that holds this vault), NOT the paying
      // source account. Paying down a card also moves cash and changes the card
      // debt rollups, so refresh the balance + debt effect groups too
      // (dashboard, accountsList, creditCardsWithDebt) — new-b7-7.
      ref.invalidate(vaultDebtSummaryProvider(widget.accountId));
      ref.invalidate(vaultItemsProvider(widget.accountId));
      invalidateAfterCardPayment(ref);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Pago registrado')));
      }
    }
  }
}

class _VaultItemDialog extends ConsumerStatefulWidget {
  final String accountId;
  const _VaultItemDialog({required this.accountId});

  @override
  ConsumerState<_VaultItemDialog> createState() => _VaultItemDialogState();
}

class _VaultItemDialogState extends ConsumerState<_VaultItemDialog> {
  bool _isCard = true;
  String _cardType = 'debit';
  final _titleController = TextEditingController();
  final _cardNumberController = TextEditingController();
  final _cardHolderController = TextEditingController();
  final _cardExpiryController = TextEditingController();
  final _cardCvvController = TextEditingController();
  final _accHolderController = TextEditingController();
  final _accTypeController = TextEditingController();
  final _accNumberController = TextEditingController();
  final _cutoffDay1Controller = TextEditingController();
  final _cutoffDay2Controller = TextEditingController();
  late int _installments;

  @override
  void initState() {
    super.initState();
    _installments = 1;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _cardNumberController.dispose();
    _cardHolderController.dispose();
    _cardExpiryController.dispose();
    _cardCvvController.dispose();
    _accHolderController.dispose();
    _accTypeController.dispose();
    _accNumberController.dispose();
    _cutoffDay1Controller.dispose();
    _cutoffDay2Controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nuevo Ítem'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(
                  value: true,
                  label: Text('Tarjeta'),
                  icon: Icon(Icons.credit_card),
                ),
                ButtonSegment(
                  value: false,
                  label: Text('Cuenta'),
                  icon: Icon(Icons.account_balance),
                ),
              ],
              selected: {_isCard},
              onSelectionChanged: (value) {
                setState(() => _isCard = value.first);
              },
            ),
            const SizedBox(height: AppSpacing.lg),
            if (_isCard) ..._buildCardFields() else ..._buildAccountFields(),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        ElevatedButton(onPressed: _save, child: const Text('Guardar')),
      ],
    );
  }

  List<Widget> _buildCardFields() {
    return [
      TextField(
        controller: _titleController,
        decoration: const InputDecoration(
          labelText: 'Alias (ej. Visa Oro)',
          prefixIcon: Icon(Icons.label_outline),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      Wrap(
        spacing: AppSpacing.sm,
        children: [
          ChoiceChip(
            label: const Text('Débito'),
            selected: _cardType == 'debit',
            onSelected: (selected) {
              if (selected) setState(() => _cardType = 'debit');
            },
          ),
          ChoiceChip(
            label: const Text('Crédito'),
            selected: _cardType == 'credit',
            onSelected: (selected) {
              if (selected) setState(() => _cardType = 'credit');
            },
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.md),
      TextField(
        controller: _cardHolderController,
        decoration: const InputDecoration(labelText: 'Nombre Titular'),
        textCapitalization: TextCapitalization.words,
      ),
      const SizedBox(height: AppSpacing.md),
      TextField(
        controller: _cardNumberController,
        decoration: const InputDecoration(labelText: 'Número de Tarjeta'),
        keyboardType: TextInputType.number,
      ),
      const SizedBox(height: AppSpacing.md),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: _cardExpiryController,
              decoration: const InputDecoration(labelText: 'Exp (MM/YY)'),
              keyboardType: TextInputType.datetime,
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: TextField(
              controller: _cardCvvController,
              decoration: const InputDecoration(labelText: 'CVV'),
              keyboardType: TextInputType.number,
              obscureText: true,
            ),
          ),
        ],
      ),
      if (_cardType == 'credit') ...[
        const SizedBox(height: AppSpacing.lg),
        const Text(
          'Fecha de Corte (opcional)',
          style: TextStyle(fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _cutoffDay1Controller,
                decoration: const InputDecoration(
                  labelText: 'Corte 1 (1-31)',
                  hintText: 'ej. 10',
                ),
                keyboardType: TextInputType.number,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: TextField(
                controller: _cutoffDay2Controller,
                decoration: const InputDecoration(
                  labelText: 'Corte 2 (opcional)',
                  hintText: 'ej. 25',
                ),
                keyboardType: TextInputType.number,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            const Text('Cuotas por defecto: '),
            const SizedBox(width: AppSpacing.sm),
            DropdownButton<int>(
              value: _installments,
              items: List.generate(24, (i) => i + 1)
                  .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                  .toList(),
              onChanged: (v) => setState(() => _installments = v ?? 1),
            ),
          ],
        ),
      ],
    ];
  }

  List<Widget> _buildAccountFields() {
    return [
      TextField(
        controller: _titleController,
        decoration: const InputDecoration(
          labelText: 'Banco / Alias',
          prefixIcon: Icon(Icons.account_balance),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      TextField(
        controller: _accHolderController,
        decoration: const InputDecoration(labelText: 'Nombre Titular'),
        textCapitalization: TextCapitalization.words,
      ),
      const SizedBox(height: AppSpacing.md),
      TextField(
        controller: _accTypeController,
        decoration: const InputDecoration(labelText: 'Tipo (Ahorro/Corriente)'),
      ),
      const SizedBox(height: AppSpacing.md),
      TextField(
        controller: _accNumberController,
        decoration: const InputDecoration(labelText: 'Número de Cuenta'),
      ),
    ];
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) return;

    Map<String, dynamic> dataMap = {};
    if (_isCard) {
      dataMap = {
        'holder': _cardHolderController.text,
        'number': _cardNumberController.text,
        'expiry': _cardExpiryController.text,
        'cvv': _cardCvvController.text,
        'card_type': _cardType,
      };
      if (_cardType == 'credit') {
        final cutoffDays = <int>[];
        if (_cutoffDay1Controller.text.isNotEmpty) {
          final day = int.tryParse(_cutoffDay1Controller.text);
          if (day != null && day >= 1 && day <= 31) cutoffDays.add(day);
        }
        if (_cutoffDay2Controller.text.isNotEmpty) {
          final day = int.tryParse(_cutoffDay2Controller.text);
          if (day != null && day >= 1 && day <= 31) cutoffDays.add(day);
        }
        if (cutoffDays.isNotEmpty) {
          dataMap['cutoff_days'] = cutoffDays;
        }
        dataMap['installments'] = _installments;
        dataMap['total_debt'] = 0.0;
      }
    } else {
      dataMap = {
        'holder': _accHolderController.text,
        'type': _accTypeController.text,
        'number': _accNumberController.text,
      };
    }

    try {
      final jsonStr = jsonEncode(dataMap);
      await ref
          .read(vaultRepositoryProvider)
          .createVaultItem(widget.accountId, title, jsonStr, _isCard);
      ref.invalidate(vaultItemsProvider(widget.accountId));
      // A new card changes the debt rollups (vaultDebtSummary base +
      // creditCardsWithDebt), so refresh them too — new-b7-6.
      invalidateAfterMutation(ref, scope: {DataMutation.debtEffects});
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Error: $e")));
      }
    }
  }
}

// Dialog para editar un VaultItem
class _VaultItemEditDialog extends ConsumerStatefulWidget {
  final String accountId;
  final dynamic item;

  const _VaultItemEditDialog({required this.accountId, required this.item});

  @override
  ConsumerState<_VaultItemEditDialog> createState() =>
      _VaultItemEditDialogState();
}

class _VaultItemEditDialogState extends ConsumerState<_VaultItemEditDialog> {
  late bool _isCard;
  late String _cardType;
  late final TextEditingController _titleController;
  late final TextEditingController _cardNumberController;
  late final TextEditingController _cardHolderController;
  late final TextEditingController _cardExpiryController;
  late final TextEditingController _cardCvvController;
  late final TextEditingController _accHolderController;
  late final TextEditingController _accTypeController;
  late final TextEditingController _accNumberController;
  late final TextEditingController _cutoffDay1Controller;
  late final TextEditingController _cutoffDay2Controller;
  late int _installments;

  @override
  void initState() {
    super.initState();
    _isCard = widget.item.isCard;

    Map<String, dynamic> data;
    try {
      data = jsonDecode(widget.item.data);
    } catch (_) {
      data = {};
    }

    _titleController = TextEditingController(text: widget.item.title);
    _cardNumberController = TextEditingController(text: data['number'] ?? '');
    _cardHolderController = TextEditingController(text: data['holder'] ?? '');
    _cardExpiryController = TextEditingController(text: data['expiry'] ?? '');
    _cardCvvController = TextEditingController(text: data['cvv'] ?? '');
    _accHolderController = TextEditingController(text: data['holder'] ?? '');
    _accTypeController = TextEditingController(text: data['type'] ?? '');
    _accNumberController = TextEditingController(text: data['number'] ?? '');
    _cardType = data['card_type'] ?? 'debit';

    final cutoffDays = data['cutoff_days'] as List<dynamic>? ?? [];
    _cutoffDay1Controller = TextEditingController(
      text: cutoffDays.isNotEmpty ? cutoffDays[0].toString() : '',
    );
    _cutoffDay2Controller = TextEditingController(
      text: cutoffDays.length > 1 ? cutoffDays[1].toString() : '',
    );
    _installments = (data['installments'] as num?)?.toInt() ?? 1;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _cardNumberController.dispose();
    _cardHolderController.dispose();
    _cardExpiryController.dispose();
    _cardCvvController.dispose();
    _accHolderController.dispose();
    _accTypeController.dispose();
    _accNumberController.dispose();
    _cutoffDay1Controller.dispose();
    _cutoffDay2Controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Editar Ítem'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(
                  value: true,
                  label: Text('Tarjeta'),
                  icon: Icon(Icons.credit_card),
                ),
                ButtonSegment(
                  value: false,
                  label: Text('Cuenta'),
                  icon: Icon(Icons.account_balance),
                ),
              ],
              selected: {_isCard},
              onSelectionChanged: (value) {
                setState(() => _isCard = value.first);
              },
            ),
            const SizedBox(height: AppSpacing.lg),
            if (_isCard) ..._buildCardFields() else ..._buildAccountFields(),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        ElevatedButton(onPressed: _save, child: const Text('Guardar')),
      ],
    );
  }

  List<Widget> _buildCardFields() {
    final isCredit = _cardType == 'credit';
    return [
      TextField(
        controller: _titleController,
        decoration: const InputDecoration(
          labelText: 'Alias (ej. Visa Oro)',
          prefixIcon: Icon(Icons.label_outline),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      Wrap(
        spacing: AppSpacing.sm,
        children: [
          ChoiceChip(
            label: const Text('Débito'),
            selected: _cardType == 'debit',
            onSelected: (selected) {
              if (selected) setState(() => _cardType = 'debit');
            },
          ),
          ChoiceChip(
            label: const Text('Crédito'),
            selected: _cardType == 'credit',
            onSelected: (selected) {
              if (selected) setState(() => _cardType = 'credit');
            },
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.md),
      TextField(
        controller: _cardHolderController,
        decoration: const InputDecoration(labelText: 'Nombre Titular'),
        textCapitalization: TextCapitalization.words,
      ),
      const SizedBox(height: AppSpacing.md),
      TextField(
        controller: _cardNumberController,
        decoration: const InputDecoration(labelText: 'Número de Tarjeta'),
        keyboardType: TextInputType.number,
      ),
      const SizedBox(height: AppSpacing.md),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: _cardExpiryController,
              decoration: const InputDecoration(labelText: 'Exp (MM/YY)'),
              keyboardType: TextInputType.datetime,
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: TextField(
              controller: _cardCvvController,
              decoration: const InputDecoration(labelText: 'CVV'),
              keyboardType: TextInputType.number,
              obscureText: true,
            ),
          ),
        ],
      ),
      if (isCredit) ...[
        const SizedBox(height: AppSpacing.lg),
        const Text(
          'Fecha de Corte (opcional)',
          style: TextStyle(fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _cutoffDay1Controller,
                decoration: const InputDecoration(
                  labelText: 'Corte 1 (1-31)',
                  hintText: 'ej. 10',
                ),
                keyboardType: TextInputType.number,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: TextField(
                controller: _cutoffDay2Controller,
                decoration: const InputDecoration(
                  labelText: 'Corte 2 (opcional)',
                  hintText: 'ej. 25',
                ),
                keyboardType: TextInputType.number,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            const Text('Cuotas por defecto: '),
            const SizedBox(width: AppSpacing.sm),
            DropdownButton<int>(
              value: _installments,
              items: List.generate(24, (i) => i + 1)
                  .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                  .toList(),
              onChanged: (v) => setState(() => _installments = v ?? 1),
            ),
          ],
        ),
      ],
    ];
  }

  List<Widget> _buildAccountFields() {
    return [
      TextField(
        controller: _titleController,
        decoration: const InputDecoration(
          labelText: 'Banco / Alias',
          prefixIcon: Icon(Icons.account_balance),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      TextField(
        controller: _accHolderController,
        decoration: const InputDecoration(labelText: 'Nombre Titular'),
        textCapitalization: TextCapitalization.words,
      ),
      const SizedBox(height: AppSpacing.md),
      TextField(
        controller: _accTypeController,
        decoration: const InputDecoration(labelText: 'Tipo (Ahorro/Corriente)'),
      ),
      const SizedBox(height: AppSpacing.md),
      TextField(
        controller: _accNumberController,
        decoration: const InputDecoration(labelText: 'Número de Cuenta'),
      ),
    ];
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) return;

    Map<String, dynamic> dataMap = {};
    if (_isCard) {
      dataMap = {
        'holder': _cardHolderController.text,
        'number': _cardNumberController.text,
        'expiry': _cardExpiryController.text,
        'cvv': _cardCvvController.text,
        'card_type': _cardType,
      };
      if (_cardType == 'credit') {
        final cutoffDays = <int>[];
        if (_cutoffDay1Controller.text.isNotEmpty) {
          final day = int.tryParse(_cutoffDay1Controller.text);
          if (day != null && day >= 1 && day <= 31) cutoffDays.add(day);
        }
        if (_cutoffDay2Controller.text.isNotEmpty) {
          final day = int.tryParse(_cutoffDay2Controller.text);
          if (day != null && day >= 1 && day <= 31) cutoffDays.add(day);
        }
        if (cutoffDays.isNotEmpty) {
          dataMap['cutoff_days'] = cutoffDays;
        }
        dataMap['installments'] = _installments;
      }
    } else {
      dataMap = {
        'holder': _accHolderController.text,
        'type': _accTypeController.text,
        'number': _accNumberController.text,
      };
    }

    try {
      final jsonStr = jsonEncode(dataMap);
      await ref
          .read(vaultRepositoryProvider)
          .updateVaultItem(
            widget.accountId,
            widget.item.id,
            title,
            jsonStr,
            _isCard,
          );
      ref.invalidate(vaultItemsProvider(widget.accountId));
      // Editing a card can change its debt config, so refresh the debt rollups
      // (vaultDebtSummary base + creditCardsWithDebt) too — new-b7-6.
      invalidateAfterMutation(ref, scope: {DataMutation.debtEffects});
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Error: $e")));
      }
    }
  }
}

class _VaultItemCard extends ConsumerStatefulWidget {
  final dynamic item;
  final String accountId;

  const _VaultItemCard({required this.item, required this.accountId});

  @override
  ConsumerState<_VaultItemCard> createState() => _VaultItemCardState();
}

class _VaultItemCardState extends ConsumerState<_VaultItemCard> {
  bool _isObscured = true;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    Map<String, dynamic> data;
    try {
      data = jsonDecode(item.data);
    } catch (_) {
      data = {'raw': item.data};
    }

    return AppCard(
      style: AppCardStyle.elevated,
      child: ExpansionTile(
        leading: Container(
          padding: const EdgeInsets.all(AppSpacing.sm),
          decoration: BoxDecoration(
            color: context.stateFill(AppColors.primary),
            borderRadius: BorderRadius.circular(AppSpacing.buttonRadius),
          ),
          child: Icon(
            item.isCard ? Icons.credit_card : Icons.account_balance,
            color: AppColors.primary,
          ),
        ),
        title: Text(item.title, style: Theme.of(context).textTheme.titleSmall),
        subtitle: Text(
          item.isCard ? 'Tarjeta' : 'Cuenta Vinculada',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: Icon(_isObscured ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _isObscured = !_isObscured),
            ),
            const Icon(Icons.drag_handle, color: AppColors.textMuted),
          ],
        ),
        children: [
          Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              children: [
                if (item.isCard) ...[
                  _buildDetailRow("Titular", data['holder']),
                  _buildDetailRow(
                    "Número",
                    data['number'],
                    display: formatCardNumber(data['number'] ?? ''),
                    isSensitive: true,
                    copyable: true,
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: _buildDetailRow(
                          "Vence",
                          data['expiry'],
                          display: formatCardExpiry(data['expiry'] ?? ''),
                          isSensitive: true,
                        ),
                      ),
                      Expanded(
                        child: _buildDetailRow(
                          "CVV",
                          data['cvv'],
                          isSensitive: true,
                          copyable: true,
                        ),
                      ),
                    ],
                  ),
                ] else ...[
                  _buildDetailRow("Titular", data['holder']),
                  _buildDetailRow("Tipo", data['type']),
                  _buildDetailRow(
                    "Número",
                    data['number'],
                    isSensitive: true,
                    copyable: true,
                  ),
                ],
                const SizedBox(height: AppSpacing.md),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton.icon(
                      onPressed: () => _showEditDialog(context, item),
                      icon: const Icon(
                        Icons.edit_outlined,
                        color: AppColors.info,
                        size: 20,
                      ),
                      label: const Text(
                        'Editar',
                        style: TextStyle(color: AppColors.info),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    TextButton.icon(
                      onPressed: () =>
                          _confirmDelete(context, widget.accountId, item.id),
                      icon: const Icon(
                        Icons.delete_outline,
                        color: AppColors.expense,
                        size: 20,
                      ),
                      label: const Text(
                        'Eliminar',
                        style: TextStyle(color: AppColors.expense),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(
    String label,
    String? value, {
    String? display,
    bool isSensitive = false,
    bool copyable = false,
  }) {
    if (value == null || value.isEmpty) return const SizedBox.shrink();

    final shown = (display == null || display.isEmpty) ? value : display;
    final displayValue = (isSensitive && _isObscured) ? '•••• ••••' : shown;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
          ),
          Row(
            children: [
              Text(
                displayValue,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
              ),
              if (copyable && (!isSensitive || !_isObscured))
                Padding(
                  padding: const EdgeInsets.only(left: AppSpacing.sm),
                  child: InkWell(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: value));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text("Copiado"),
                          duration: Duration(seconds: 1),
                        ),
                      );
                    },
                    child: const Icon(
                      Icons.copy,
                      size: 16,
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  void _confirmDelete(
    BuildContext context,
    String accountId,
    String itemId,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Eliminar ítem"),
        content: const Text("¿Estás seguro?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("Cancelar"),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: AppColors.expense),
            onPressed: () => Navigator.pop(context, true),
            child: const Text("Eliminar"),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await ref
            .read(vaultRepositoryProvider)
            .deleteVaultItem(accountId, itemId);
        // Only refresh the list when the server actually deleted the item.
        ref.invalidate(vaultItemsProvider(accountId));
        ref.invalidate(vaultDebtSummaryProvider(accountId));
      } on HasMovementsFailure {
        if (!context.mounted) return;
        // The card has movements, so it cannot be hard-deleted without losing
        // history. Offer to settle its debt (no cash moved) and archive it.
        await _offerSettleAndArchive(context, accountId, itemId);
      } on DataFailure {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudo eliminar el ítem. Intenta de nuevo.'),
          ),
        );
      }
    }
  }

  Future<void> _offerSettleAndArchive(
    BuildContext context,
    String accountId,
    String itemId,
  ) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('La tarjeta tiene movimientos'),
        content: const Text(
          'No se puede borrar sin perder el historial. ¿Querés saldar su deuda '
          '(sin descontar de tus cuentas) y archivar la tarjeta? Es reversible.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Saldar y archivar'),
          ),
        ],
      ),
    );
    if (go != true) return;
    try {
      final repo = ref.read(vaultRepositoryProvider);
      await repo.settleCardDebt(accountId, itemId);
      await repo.archiveCard(accountId, itemId);
      ref.invalidate(vaultItemsProvider(accountId));
      ref.invalidate(vaultDebtSummaryProvider(accountId));
      ref.invalidate(creditCardsWithDebtProvider);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Deuda saldada y tarjeta archivada')),
      );
    } catch (_) {
      // settle may have succeeded even if archive failed, so re-fetch: the UI
      // then reflects the real (possibly now-zero) debt instead of a stale value.
      ref.invalidate(vaultItemsProvider(accountId));
      ref.invalidate(vaultDebtSummaryProvider(accountId));
      ref.invalidate(creditCardsWithDebtProvider);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo saldar/archivar. Intenta de nuevo.'),
        ),
      );
    }
  }

  void _showEditDialog(BuildContext context, dynamic item) {
    showDialog(
      context: context,
      builder: (context) =>
          _VaultItemEditDialog(accountId: widget.accountId, item: item),
    );
  }
}

/// Botón tipo "píldora" del header de la cuenta para abrir "Ajustar saldo".
/// Usa el mismo color de texto adaptativo del header (oscuro sobre marcas
/// claras como el amarillo de Bancolombia/Pibank, blanco sobre marcas oscuras).
class _AdjustBalanceButton extends StatelessWidget {
  const _AdjustBalanceButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final onBrand =
        IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface;
    return TextButton.icon(
      key: const Key('adjust-balance-button'),
      onPressed: onPressed,
      icon: const Icon(Icons.tune_rounded, size: 18),
      label: const Text('Ajustar saldo'),
      style: TextButton.styleFrom(
        foregroundColor: onBrand,
        backgroundColor: onBrand.withValues(alpha: 0.14),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        shape: const StadiumBorder(),
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

/// Textos e iconos de la sección de bolsillos de la bóveda.
///
/// Las cuentas de inversión (accountType == 'investment') reutilizan el
/// mismo backend de bolsillos, pero se muestran como "Inversiones": plata
/// separada del disponible que vuelve a la cuenta al retirarla.
class PocketSectionCopy {
  const PocketSectionCopy._(this.isInvestment);

  factory PocketSectionCopy.forAccountType(String? accountType) =>
      PocketSectionCopy._(accountType?.toLowerCase() == 'investment');

  final bool isInvestment;

  String get sectionTitle => isInvestment ? 'Inversiones' : 'Bolsillos';
  String get emptyText =>
      isInvestment ? 'Sin inversiones aún' : 'Sin bolsillos aún';
  IconData get emptyIcon =>
      isInvestment ? Icons.trending_up_rounded : Icons.savings_outlined;
  IconData get itemIcon =>
      isInvestment ? Icons.trending_up_rounded : Icons.savings;

  String get createTitle => isInvestment ? 'Nueva inversión' : 'Nuevo Bolsillo';
  String? get nameHint =>
      isInvestment ? 'Ej: Acciones GEB, Bitcoin, CDT' : null;
  String get editTitle => isInvestment ? 'Editar inversión' : 'Editar Bolsillo';
  String get editNameHint =>
      isInvestment ? 'Nombre de la inversión' : 'Nombre del bolsillo';

  String amountTitle({required bool isDeposit, required String name}) {
    if (!isInvestment) return isDeposit ? 'Agregar' : 'Sacar';
    return isDeposit ? 'Invertir en $name' : 'Retirar de inversión';
  }

  String get deleteTitle =>
      isInvestment ? 'Eliminar inversión' : 'Eliminar Bolsillo';

  /// Al eliminar un bolsillo/inversión, fz_delete_pocket devuelve su saldo
  /// a la cuenta (no se pierde), por eso en inversiones se dice así.
  String deleteMessage(String name) => isInvestment
      ? '¿Eliminar inversión "$name"? Su saldo volverá al disponible de la '
            'cuenta.'
      : '¿Eliminar "$name"? Se perderá el saldo.';
}

/// Botón de acción compacto de una fila de bolsillo/inversión, para que el
/// nombre (p. ej. "Emergencias") no se parta por falta de ancho.
class _PocketActionButton extends StatelessWidget {
  const _PocketActionButton({
    required this.icon,
    required this.color,
    required this.onPressed,
    required this.tooltip,
    this.iconSize = 24,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onPressed;
  final String tooltip;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon, size: iconSize, color: color),
      onPressed: onPressed,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 40),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}
