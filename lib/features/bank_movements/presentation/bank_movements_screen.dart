import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'dart:async';

import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/core/theme/app_typography.dart';
import 'package:finanzapp_v2/features/bank_movements/data/bank_movements_provider.dart';
import 'package:finanzapp_v2/features/bank_movements/domain/bank_movement_filters.dart';
import 'package:finanzapp_v2/features/bank_movements/presentation/widgets/bank_movement_tile.dart';
import 'package:finanzapp_v2/shared/ui/widgets/app_skeleton.dart';
import 'package:finanzapp_v2/shared/ui/widgets/empty_state.dart';
import 'package:finanzapp_v2/shared/ui/widgets/summary_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

/// Full movement history of one bank: every account/pocket/card movement,
/// grouped by day, with filters, search, totals and incremental loading.
class BankMovementsScreen extends ConsumerStatefulWidget {
  const BankMovementsScreen({
    super.key,
    required this.accountId,
    required this.accountName,
    this.pageSize = 40,
  });

  final String accountId;
  final String accountName;

  /// Movements revealed per scroll step.
  final int pageSize;

  @override
  ConsumerState<BankMovementsScreen> createState() =>
      _BankMovementsScreenState();
}

class _BankMovementsScreenState extends ConsumerState<BankMovementsScreen> {
  final ScrollController _scroll = ScrollController();
  final TextEditingController _search = TextEditingController();
  Timer? _debounce;

  BankMovementFilter _filter = const BankMovementFilter();
  late int _visible = widget.pageSize;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 400) {
      setState(() => _visible += widget.pageSize);
    }
  }

  void _setFilter(BankMovementFilter f) {
    setState(() {
      _filter = f;
      _visible = widget.pageSize;
    });
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      _setFilter(_filter.copyWith(query: value));
    });
  }

  Future<void> _refresh() async {
    ref.invalidate(bankMovementsProvider(widget.accountId));
    try {
      await ref.read(bankMovementsProvider(widget.accountId).future);
    } catch (_) {
      // The error state is rendered by build.
    }
  }

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final current = _filter.from != null && _filter.to != null
        ? DateTimeRange(start: _filter.from!, end: _filter.to!)
        : null;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: current,
      locale: const Locale('es', 'CO'),
    );
    if (picked == null || !mounted) return;
    _setFilter(
      _filter.copyWith(
        period: BankPeriodPreset.custom,
        from: picked.start,
        to: picked.end,
      ),
    );
  }

  void _clearFilters() {
    _search.clear();
    _setFilter(const BankMovementFilter());
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(bankMovementsProvider(widget.accountId));

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Movimientos'),
            Text(widget.accountName, style: AppTypography.labelSmall),
          ],
        ),
      ),
      body: async.when(
        loading: () => const SkeletonList(),
        error: (e, _) => _ErrorView(onRetry: _refresh),
        data: (data) => _buildData(context, data),
      ),
    );
  }

  Widget _buildData(BuildContext context, BankMovementsData data) {
    final filtered = applyBankMovementFilter(
      data.movements,
      _filter,
      now: DateTime.now(),
    );
    final totals = computeBankMovementTotals(filtered);
    final shown = filtered.take(_visible).toList();
    final groups = groupBankMovementsByDay(shown);
    final hasMore = filtered.length > shown.length;

    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(child: _buildHeader(context, data, totals)),
          if (data.movements.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.receipt_long_outlined,
                title: 'Sin movimientos',
                subtitle: 'Este banco aún no tiene movimientos registrados',
              ),
            )
          else if (filtered.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.filter_alt_off_outlined,
                title: 'Nada con esos filtros',
                subtitle: 'Prueba con otro período o quita algún filtro',
                actionLabel: 'Quitar filtros',
                onAction: _clearFilters,
              ),
            )
          else
            for (final group in groups) ...[
              SliverToBoxAdapter(child: _DayHeader(group: group)),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                sliver: SliverList.builder(
                  itemCount: group.movements.length,
                  itemBuilder: (context, i) {
                    final m = group.movements[i];
                    return BankMovementTile(
                      key: ValueKey(m.id),
                      movement: m,
                      onTap: () => context.push(
                        '/transactions/add',
                        extra: m.transaction,
                      ),
                    );
                  },
                ),
              ),
            ],
          SliverToBoxAdapter(
            child: Padding(
              padding: scrollPaddingWithBottomInset(
                context,
                const EdgeInsets.all(AppSpacing.xxl),
              ),
              child: Center(
                child: hasMore
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : filtered.isEmpty
                    ? const SizedBox.shrink()
                    : Text(
                        'Fin del historial · ${filtered.length} movimientos',
                        style: AppTypography.labelSmall,
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    BankMovementsData data,
    BankMovementTotals totals,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SummaryRow(
            items: [
              SummaryTileData(
                title: 'Ingresos',
                amount: totals.income,
                icon: Icons.arrow_downward_rounded,
                type: SummaryTileType.income,
                format: bankCurrency,
              ),
              SummaryTileData(
                title: 'Egresos',
                amount: totals.expense,
                icon: Icons.arrow_upward_rounded,
                type: SummaryTileType.expense,
                format: bankCurrency,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            [
              '${totals.count} movimientos',
              if (totals.cardPurchases > 0)
                'Compras con tarjeta: ${bankCurrency.format(totals.cardPurchases)} (no incluidas)',
              'Las transferencias internas no se suman',
            ].join(' · '),
            style: AppTypography.labelSmall,
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _search,
            onChanged: _onSearchChanged,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Buscar por descripción, categoría o monto',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _search.clear();
                        _setFilter(_filter.copyWith(query: ''));
                      },
                    ),
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          _ChipRow(
            children: [
              for (final entry in const {
                BankMovementTypeFilter.all: 'Todos',
                BankMovementTypeFilter.income: 'Ingresos',
                BankMovementTypeFilter.expense: 'Gastos',
                BankMovementTypeFilter.transfer: 'Transferencias',
                BankMovementTypeFilter.card: 'Tarjeta',
              }.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: _filter.type == entry.key,
                  onSelected: (_) =>
                      _setFilter(_filter.copyWith(type: entry.key)),
                ),
            ],
          ),
          _ChipRow(
            children: [
              ChoiceChip(
                avatar: const Icon(Icons.calendar_month, size: 16),
                label: const Text('Todo'),
                selected: _filter.period == BankPeriodPreset.all,
                onSelected: (_) => _setFilter(
                  _filter.copyWith(
                    period: BankPeriodPreset.all,
                    clearRange: true,
                  ),
                ),
              ),
              ChoiceChip(
                label: const Text('Este mes'),
                selected: _filter.period == BankPeriodPreset.thisMonth,
                onSelected: (_) => _setFilter(
                  _filter.copyWith(
                    period: BankPeriodPreset.thisMonth,
                    clearRange: true,
                  ),
                ),
              ),
              ChoiceChip(
                label: const Text('Mes pasado'),
                selected: _filter.period == BankPeriodPreset.lastMonth,
                onSelected: (_) => _setFilter(
                  _filter.copyWith(
                    period: BankPeriodPreset.lastMonth,
                    clearRange: true,
                  ),
                ),
              ),
              ChoiceChip(
                label: Text(_rangeLabel()),
                selected: _filter.period == BankPeriodPreset.custom,
                onSelected: (_) => _pickRange(),
              ),
            ],
          ),
          if (_sources(data).length > 1)
            _ChipRow(
              children: [
                for (final s in _sources(data))
                  ChoiceChip(
                    avatar: Icon(s.icon, size: 16),
                    label: Text(s.label),
                    selected: _filter.source == s.filter,
                    onSelected: (_) =>
                        _setFilter(_filter.copyWith(source: s.filter)),
                  ),
              ],
            ),
          if (_filter.isActive)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _clearFilters,
                icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
                label: const Text('Quitar filtros'),
              ),
            ),
        ],
      ),
    );
  }

  String _rangeLabel() {
    final f = _filter.from;
    final t = _filter.to;
    if (_filter.period != BankPeriodPreset.custom || f == null || t == null) {
      return 'Rango…';
    }
    final fmt = DateFormat('d MMM', 'es_CO');
    return '${fmt.format(f)} – ${fmt.format(t)}';
  }

  /// Account, pockets and credit cards that actually have movements.
  List<_Source> _sources(BankMovementsData data) {
    final pocketIds = <String>{};
    final cardIds = <String>{};
    for (final m in data.movements) {
      final p = m.transaction.pocketId;
      if (p != null) pocketIds.add(p);
      final c = m.transaction.vaultCardId;
      if (c != null && data.context.cardNames.containsKey(c)) cardIds.add(c);
    }
    return [
      const _Source(
        'Todo el banco',
        Icons.account_balance_outlined,
        AllSources(),
      ),
      if (pocketIds.isNotEmpty || cardIds.isNotEmpty)
        const _Source('Cuenta', Icons.wallet_outlined, MainAccountSource()),
      for (final id in pocketIds)
        _Source(
          data.context.pocketNames[id] ?? data.context.pocketNoun,
          data.context.bankIsInvestment
              ? Icons.trending_up_rounded
              : Icons.savings_outlined,
          PocketSource(id),
        ),
      for (final id in cardIds)
        _Source(
          data.context.cardNames[id] ?? 'Tarjeta',
          Icons.credit_card_outlined,
          CardSource(id),
        ),
    ];
  }
}

class _Source {
  const _Source(this.label, this.icon, this.filter);
  final String label;
  final IconData icon;
  final BankSourceFilter filter;
}

class _ChipRow extends StatelessWidget {
  const _ChipRow({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final c in children)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: c,
            ),
        ],
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.group});
  final BankMovementDayGroup group;

  String _label() {
    final today = bogotaDay(DateTime.now());
    final d = group.day;
    if (d == today) return 'Hoy';
    if (d == today.subtract(const Duration(days: 1))) return 'Ayer';
    final text = DateFormat("EEEE d 'de' MMMM", 'es_CO').format(d);
    return text[0].toUpperCase() + text.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    final net = group.net;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.xs,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(_label(), style: AppTypography.labelLarge),
          if (net != 0)
            Text(
              '${net > 0 ? '+ ' : '- '}${bankCurrency.format(net.abs())}',
              style: AppTypography.labelSmall.copyWith(
                color: net > 0 ? AppColors.income : AppColors.expense,
              ),
            ),
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.onRetry});
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: AppColors.expense),
            const SizedBox(height: AppSpacing.md),
            const Text('No se pudieron cargar los movimientos'),
            const SizedBox(height: AppSpacing.md),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }
}
