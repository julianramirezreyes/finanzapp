import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/core/theme/app_typography.dart';
import 'package:finanzapp_v2/features/trades/data/trade_provider.dart';
import 'package:finanzapp_v2/shared/ui/dialogs/confirm_dialog.dart';
import 'package:finanzapp_v2/shared/ui/widgets/app_card.dart';
import 'package:finanzapp_v2/shared/ui/widgets/empty_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

class TradeScreen extends ConsumerStatefulWidget {
  const TradeScreen({super.key});

  @override
  ConsumerState<TradeScreen> createState() => _TradeScreenState();
}

class _TradeScreenState extends ConsumerState<TradeScreen> {
  final _searchController = TextEditingController();
  TradeListFilter _filter = TradeListFilter.all;
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _delete(TradeItem item) async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Eliminar producto',
      message: 'Se borra ${item.name} de compra y venta.',
      confirmText: 'Eliminar',
      isDestructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(tradeRepositoryProvider).delete(item.id);
      ref.invalidate(tradeItemsProvider);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final itemsAsync = ref.watch(tradeItemsProvider);
    final currency = NumberFormat.currency(
      locale: 'es_CO',
      symbol: '\$',
      decimalDigits: 0,
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Compra y venta')),
      body: itemsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Error: $error')),
        data: (items) {
          final totals = tradeTotals(items);
          final visible = filterTrades(items, query: _query, filter: _filter);
          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: scrollPaddingWithBottomInset(
                    context,
                    const EdgeInsets.all(AppSpacing.lg),
                  ),
                  children: [
                    _TotalsCard(totals: totals, currency: currency),
                    const SizedBox(height: AppSpacing.lg),
                    _SearchField(
                      controller: _searchController,
                      onChanged: (value) => setState(() => _query = value),
                      onClear: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _FilterChips(
                      selected: _filter,
                      onSelected: (value) => setState(() => _filter = value),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    if (visible.isEmpty)
                      EmptyState(
                        icon: Icons.search_off,
                        title: items.isEmpty
                            ? 'Todavía no hay productos'
                            : 'Ningún producto coincide',
                        subtitle: items.isEmpty
                            ? 'Registra una compra o una venta para empezar.'
                            : 'Prueba con otro nombre o cambia el filtro.',
                        actionLabel: _query.isEmpty ? null : 'Limpiar búsqueda',
                        onAction: _query.isEmpty
                            ? null
                            : () {
                                _searchController.clear();
                                setState(() => _query = '');
                              },
                      )
                    else ...[
                      for (final item in visible) ...[
                        _TradeCard(
                          item: item,
                          query: _query,
                          currency: currency,
                          onDelete: () => _delete(item),
                          onOpen: () => context.push('/trades/item/${item.id}'),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                      if (_query.trim().isNotEmpty)
                        Text(
                          visible.length == 1
                              ? '1 resultado'
                              : '${visible.length} resultados',
                          style: AppTypography.labelMedium,
                        ),
                    ],
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.sm,
                    AppSpacing.lg,
                    AppSpacing.lg,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => context.push('/trades/purchase'),
                          child: const Text('Nueva compra'),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () => context.push('/trades/sale'),
                          child: const Text('Nueva venta'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TotalsCard extends StatelessWidget {
  final TradeTotals totals;
  final NumberFormat currency;

  const _TotalsCard({required this.totals, required this.currency});

  @override
  Widget build(BuildContext context) {
    final gainColor = totals.profit >= 0 ? AppColors.income : AppColors.expense;
    return AppCard(
      child: Column(
        children: [
          Text(
            totals.averagePercent == null
                ? 'Ganancia promedio —'
                : 'Ganancia promedio ${formatTradePercent(totals.averagePercent!)}',
            style: AppTypography.labelMedium.copyWith(
              color: totals.averagePercent == null
                  ? AppColors.textSecondary
                  : totals.averagePercent! >= 0
                  ? AppColors.income
                  : AppColors.expense,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              _TotalColumn(
                label: 'Gastado',
                amount: currency.format(totals.spent),
                color: null,
              ),
              _divider(),
              _TotalColumn(
                label: 'Vendido',
                amount: currency.format(totals.received),
                color: AppColors.income,
              ),
              _divider(),
              _TotalColumn(
                label: 'Ganancia',
                amount: currency.format(totals.profit),
                color: gainColor,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _divider() {
    return const SizedBox(
      height: 36,
      child: VerticalDivider(width: AppSpacing.lg),
    );
  }
}

class _TotalColumn extends StatelessWidget {
  final String label;
  final String amount;
  final Color? color;

  const _TotalColumn({
    required this.label,
    required this.amount,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(label, style: AppTypography.labelMedium.copyWith(color: color)),
          const SizedBox(height: AppSpacing.xs),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              amount,
              style: AppTypography.titleSmall.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  const _SearchField({
    required this.controller,
    required this.onChanged,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
      borderSide: BorderSide(color: context.border),
    );
    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: 'Buscar producto',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Limpiar',
                onPressed: onClear,
                icon: const Icon(Icons.close),
              ),
        filled: true,
        fillColor: context.surface,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
        ),
      ),
    );
  }
}

class _FilterChips extends StatelessWidget {
  final TradeListFilter selected;
  final ValueChanged<TradeListFilter> onSelected;

  const _FilterChips({required this.selected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        _chip(context, 'Todos', TradeListFilter.all),
        _chip(context, 'En inventario', TradeListFilter.inventory),
        _chip(context, 'Vendidos', TradeListFilter.sold),
      ],
    );
  }

  Widget _chip(BuildContext context, String label, TradeListFilter value) {
    final isSelected = selected == value;
    return Material(
      color: isSelected ? AppColors.primary : context.surface,
      borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
        onTap: () => onSelected(value),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
            border: Border.all(
              color: isSelected ? AppColors.primary : context.border,
            ),
          ),
          child: Text(
            label,
            style: AppTypography.labelLarge.copyWith(
              color: isSelected ? AppColors.textOnPrimary : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _TradeCard extends StatelessWidget {
  final TradeItem item;
  final String query;
  final NumberFormat currency;
  final VoidCallback onDelete;
  final VoidCallback onOpen;

  const _TradeCard({
    required this.item,
    required this.query,
    required this.currency,
    required this.onDelete,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final profit = item.profit;
    final profitColor = (profit ?? 0) >= 0
        ? AppColors.income
        : AppColors.expense;
    final investments = item.investments.length;
    return AppCard(
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _highlightedName(context)),
              const SizedBox(width: AppSpacing.sm),
              _StatusPill(sold: item.isSold),
              IconButton(
                tooltip: 'Eliminar',
                onPressed: onDelete,
                icon: const Icon(Icons.close, color: AppColors.textMuted),
              ),
            ],
          ),
          if (item.isSold) ...[
            Text(
              'Costo ${currency.format(item.totalCost)}',
              style: AppTypography.bodySmall,
            ),
            const SizedBox(height: AppSpacing.xs),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Venta ${currency.format(item.salePrice)}',
                    style: AppTypography.bodySmall,
                  ),
                ),
                Text(
                  (profit ?? 0) >= 0
                      ? 'Ganancia +${currency.format(profit)}'
                      : 'Pérdida ${currency.format(profit!.abs())}',
                  style: AppTypography.labelMedium.copyWith(color: profitColor),
                ),
              ],
            ),
            if (investments > 0) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                investments == 1
                    ? '1 inversión incluida'
                    : '$investments inversiones incluidas',
                style: AppTypography.bodySmall,
              ),
            ],
            if (item.description.trim().isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                item.description.trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.bodySmall,
              ),
            ],
          ] else ...[
            Text(
              'Pagado ${currency.format(item.totalCost)}',
              style: AppTypography.bodyMedium,
            ),
            if (investments > 0) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                investments == 1
                    ? '1 inversión incluida'
                    : '$investments inversiones incluidas',
                style: AppTypography.bodySmall,
              ),
            ],
            if (item.description.trim().isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                item.description.trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.bodySmall,
              ),
            ],
            const SizedBox(height: AppSpacing.xs),
            Text(
              _dateLabel(item.purchasedOn),
              style: AppTypography.labelMedium,
            ),
          ],
        ],
      ),
    );
  }

  Widget _highlightedName(BuildContext context) {
    final parts = tradeNameParts(item.name, query);
    return Text.rich(
      TextSpan(
        children: [
          for (final part in parts)
            TextSpan(
              text: part.text,
              style: AppTypography.titleSmall.copyWith(
                color: part.match ? AppColors.primary : null,
              ),
            ),
        ],
      ),
    );
  }

  String _dateLabel(DateTime date) {
    final today = bogotaToday();
    if (date.year == today.year &&
        date.month == today.month &&
        date.day == today.day) {
      return 'Hoy';
    }
    return DateFormat('d MMM yyyy', 'es_CO').format(date);
  }
}

class _StatusPill extends StatelessWidget {
  final bool sold;

  const _StatusPill({required this.sold});

  @override
  Widget build(BuildContext context) {
    final color = sold ? AppColors.textSecondary : AppColors.income;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: context.stateFill(color),
        borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
      ),
      child: Text(
        sold ? 'Vendido' : 'En inventario',
        style: AppTypography.labelSmall.copyWith(color: color),
      ),
    );
  }
}
