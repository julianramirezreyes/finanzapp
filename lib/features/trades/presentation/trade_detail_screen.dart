import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/core/theme/app_typography.dart';
import 'package:finanzapp_v2/features/trades/data/official_trm.dart';
import 'package:finanzapp_v2/features/trades/data/trade_provider.dart';
import 'package:finanzapp_v2/features/trades/presentation/trade_fields.dart';
import 'package:finanzapp_v2/shared/ui/dialogs/confirm_dialog.dart';
import 'package:finanzapp_v2/shared/ui/widgets/app_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

class TradeDetailScreen extends ConsumerStatefulWidget {
  final String id;

  const TradeDetailScreen({super.key, required this.id});

  @override
  ConsumerState<TradeDetailScreen> createState() => _TradeDetailScreenState();
}

class _TradeDetailScreenState extends ConsumerState<TradeDetailScreen> {
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _costController = TextEditingController();
  final _saleController = TextEditingController();
  final _noteController = TextEditingController();
  final _investmentController = TextEditingController();
  final _rateController = TextEditingController();
  DateTime _purchasedOn = bogotaToday();
  DateTime _soldOn = bogotaToday();
  DateTime _investedOn = bogotaToday();
  bool _seeded = false;
  bool _seeding = false;
  bool _saving = false;
  bool _adding = false;
  bool _usd = false;
  bool _rateEdited = false;
  bool _writingRate = false;
  bool _loadingRate = false;

  @override
  void initState() {
    super.initState();
    _costController.addListener(() {
      if (_seeding || !mounted) return;
      setState(() {});
    });
    _rateController.addListener(() {
      if (_writingRate || _seeding || !mounted) return;
      _rateEdited = true;
      setState(() {});
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _costController.dispose();
    _saleController.dispose();
    _noteController.dispose();
    _investmentController.dispose();
    _rateController.dispose();
    super.dispose();
  }

  void _seed(TradeItem item) {
    if (_seeded) return;
    _seeded = true;
    _seeding = true;
    _nameController.text = item.name;
    _descriptionController.text = item.description;
    _usd = item.isUsd;
    if (item.isUsd) {
      _costController.text = formatTradeAmountInput(
        item.amountUsd!.toStringAsFixed(2),
        decimalDigits: 2,
      );
      _writingRate = true;
      _rateController.text = formatTradeAmountInput(
        item.fxRate!.toStringAsFixed(2),
        decimalDigits: 2,
      );
      _writingRate = false;
    } else {
      _costController.text = formatTradeAmountInput(
        item.cost.round().toString(),
      );
    }
    _purchasedOn = item.purchasedOn;
    if (item.salePrice != null) {
      _saleController.text = formatTradeAmountInput(
        item.salePrice!.round().toString(),
      );
    }
    if (item.soldOn != null) _soldOn = item.soldOn!;
    _seeding = false;
  }

  Future<void> _setUsd(bool usd, TradeItem item) async {
    if (usd == _usd) return;
    _seeding = true;
    setState(() => _usd = usd);
    if (usd && item.isUsd) {
      _costController.text = formatTradeAmountInput(
        item.amountUsd!.toStringAsFixed(2),
        decimalDigits: 2,
      );
      _writingRate = true;
      _rateController.text = formatTradeAmountInput(
        item.fxRate!.toStringAsFixed(2),
        decimalDigits: 2,
      );
      _writingRate = false;
      _rateEdited = false;
    } else if (usd) {
      _costController.clear();
      _rateEdited = false;
      _seeding = false;
      await _loadRate();
      return;
    } else {
      _costController.text = formatTradeAmountInput(
        item.cost.round().toString(),
      );
      _rateController.clear();
    }
    _seeding = false;
    if (mounted) setState(() {});
  }

  Future<void> _loadRate() async {
    if (_rateEdited && _rateController.text.trim().isNotEmpty) return;
    setState(() => _loadingRate = true);
    final rate = await fetchOfficialTrm(_purchasedOn);
    if (!mounted || !_usd || _rateEdited) {
      if (mounted) setState(() => _loadingRate = false);
      return;
    }
    if (rate != null) {
      _writingRate = true;
      _rateController.text = formatTradeAmountInput(
        rate.toStringAsFixed(2),
        decimalDigits: 2,
      );
      _writingRate = false;
    }
    if (mounted) setState(() => _loadingRate = false);
  }

  Future<void> _save(TradeItem item) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final name = _nameController.text.trim();
    final cost = parseTradeAmount(_costController.text);
    final description = _descriptionController.text.trim();
    if (name.isEmpty) {
      _message('Ponle un nombre al producto');
      return;
    }
    if (name.length > 80) {
      _message('El nombre es muy largo');
      return;
    }
    if (description.length > 2000) {
      _message('La descripción es muy larga');
      return;
    }
    if (cost == null || cost < 0) {
      _message('El precio de compra tiene que ser cero o mayor');
      return;
    }
    final rate = parseTradeAmount(_rateController.text);
    if (_usd && (rate == null || rate <= 0)) {
      _message('Pon la TRM, los pesos por cada dólar');
      return;
    }
    final cop = _usd ? copFromUsd(usd: cost, rate: rate!) : cost;
    double? salePrice;
    if (item.isSold) {
      salePrice = parseTradeAmount(_saleController.text);
      if (salePrice == null || salePrice < 0) {
        _message('El precio de venta tiene que ser cero o mayor');
        return;
      }
    }
    setState(() => _saving = true);
    try {
      await ref
          .read(tradeRepositoryProvider)
          .update(
            id: item.id,
            name: name,
            cost: cop,
            purchasedOn: _purchasedOn,
            description: description,
            soldOn: item.isSold ? _soldOn : null,
            salePrice: salePrice,
            currency: _usd ? 'USD' : 'COP',
            amountUsd: _usd ? cost : null,
            fxRate: _usd ? rate : null,
          );
      ref.invalidate(tradeItemsProvider);
      if (mounted) _message('Cambios guardados');
    } catch (error) {
      if (mounted) _message('$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addInvestment(TradeItem item) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final note = _noteController.text.trim();
    final amount = parseTradeAmount(_investmentController.text);
    if (note.isEmpty) {
      _message('Ponle un nombre a la inversión');
      return;
    }
    if (amount == null || amount <= 0) {
      _message('El costo de la inversión tiene que ser mayor a cero');
      return;
    }
    setState(() => _adding = true);
    try {
      await ref
          .read(tradeRepositoryProvider)
          .addInvestment(
            itemId: item.id,
            note: note,
            amount: amount,
            investedOn: _investedOn,
          );
      ref.invalidate(tradeItemsProvider);
      _noteController.clear();
      _investmentController.clear();
      if (mounted) _message('Inversión agregada');
    } catch (error) {
      if (mounted) _message('$error');
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _deleteInvestment(TradeInvestment investment) async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Quitar inversión',
      message: 'Se quita ${investment.note} de este producto.',
      confirmText: 'Quitar',
      isDestructive: true,
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(tradeRepositoryProvider).deleteInvestment(investment.id);
      ref.invalidate(tradeItemsProvider);
    } catch (error) {
      if (mounted) _message('$error');
    }
  }

  Future<void> _copyDescription() async {
    final text = _descriptionController.text.trim();
    if (text.isEmpty) {
      _message('No hay descripción para copiar');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) _message('Descripción copiada');
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final itemsAsync = ref.watch(tradeItemsProvider);
    final currency = NumberFormat.currency(
      locale: 'es_CO',
      symbol: '\$',
      decimalDigits: 0,
    );
    return itemsAsync.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, _) => Scaffold(
        appBar: AppBar(title: const Text('Producto')),
        body: Center(child: Text('Error: $error')),
      ),
      data: (items) {
        TradeItem? item;
        for (final candidate in items) {
          if (candidate.id == widget.id) item = candidate;
        }
        if (item == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Producto')),
            body: const Center(child: Text('Este producto ya no está.')),
          );
        }
        _seed(item);
        return _body(item, currency);
      },
    );
  }

  Widget _body(TradeItem item, NumberFormat currency) {
    final typed = parseTradeAmount(_costController.text);
    final rate = parseTradeAmount(_rateController.text);
    final typedCost = _usd
        ? (typed != null && rate != null && rate > 0
              ? copFromUsd(usd: typed, rate: rate)
              : item.cost)
        : (typed ?? item.cost);
    final total = typedCost + item.invested;
    return Scaffold(
      appBar: AppBar(title: Text(item.name)),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: ElevatedButton(
            onPressed: _saving ? null : () => _save(item),
            child: const Text('Guardar'),
          ),
        ),
      ),
      body: ListView(
        padding: scrollPaddingWithBottomInset(
          context,
          const EdgeInsets.all(AppSpacing.lg),
        ),
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Nombre', style: AppTypography.labelLarge),
                const SizedBox(height: AppSpacing.sm),
                TextField(
                  controller: _nameController,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: tradeInputDecoration(context),
                ),
                const SizedBox(height: AppSpacing.lg),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Descripción',
                        style: AppTypography.labelLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copiar descripción',
                      onPressed: _copyDescription,
                      icon: const Icon(Icons.copy_outlined),
                    ),
                  ],
                ),
                TextField(
                  controller: _descriptionController,
                  minLines: 3,
                  maxLines: 6,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: tradeInputDecoration(
                    context,
                  ).copyWith(hintText: 'Para copiar y pegar en otro lado'),
                ),
                const SizedBox(height: AppSpacing.lg),
                TradeDateField(
                  label: 'Fecha de compra',
                  value: _purchasedOn,
                  onChanged: (value) {
                    setState(() => _purchasedOn = value);
                    if (_usd) _loadRate();
                  },
                ),
                const SizedBox(height: AppSpacing.lg),
                TradeCurrencySwitch(
                  usd: _usd,
                  onChanged: (usd) => _setUsd(usd, item),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  _usd
                      ? 'Ves el dólar con el que lo guardaste. Abajo, el valor en pesos.'
                      : 'El precio está en pesos.',
                  style: AppTypography.bodySmall.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                if (_usd) ...[
                  const SizedBox(height: AppSpacing.lg),
                  TradeAmountField(
                    label: 'TRM',
                    controller: _rateController,
                    decimalDigits: 2,
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    _loadingRate
                        ? 'Buscando la TRM oficial del día...'
                        : 'Pesos por cada dólar. Cámbiala si pagaste otra tasa.',
                    style: AppTypography.bodySmall.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                TradeAmountField(
                  label: _usd
                      ? 'Precio de compra en dólares'
                      : 'Precio de compra',
                  controller: _costController,
                  decimalDigits: _usd ? 2 : 0,
                  prefixText: _usd ? 'US\$ ' : '\$ ',
                ),
                if (item.isSold) ...[
                  const SizedBox(height: AppSpacing.lg),
                  TradeDateField(
                    label: 'Fecha de venta',
                    value: _soldOn,
                    onChanged: (value) => setState(() => _soldOn = value),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  TradeAmountField(
                    label: 'Precio de venta',
                    controller: _saleController,
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                Text(
                  'Total pagado ${currency.format(total)}',
                  style: AppTypography.titleSmall.copyWith(
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Text('Inversiones', style: AppTypography.titleSmall),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Si le cambias una pieza, agrégala aquí. Ese costo se suma a lo pagado.',
            style: AppTypography.bodySmall.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (item.investments.isEmpty)
            Text(
              'Todavía no tiene inversiones.',
              style: AppTypography.bodySmall,
            )
          else
            for (final investment in item.investments) ...[
              AppCard(
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            investment.note,
                            style: AppTypography.titleSmall,
                          ),
                          Text(
                            '${currency.format(investment.amount)} · ${DateFormat('d MMM yyyy', 'es_CO').format(investment.investedOn)}',
                            style: AppTypography.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Quitar',
                      onPressed: () => _deleteInvestment(investment),
                      icon: const Icon(Icons.close, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
          const SizedBox(height: AppSpacing.sm),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Qué fue', style: AppTypography.labelLarge),
                const SizedBox(height: AppSpacing.sm),
                TextField(
                  controller: _noteController,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: tradeInputDecoration(
                    context,
                  ).copyWith(hintText: 'Ventiladores'),
                ),
                const SizedBox(height: AppSpacing.lg),
                TradeAmountField(
                  label: 'Costo',
                  controller: _investmentController,
                ),
                const SizedBox(height: AppSpacing.lg),
                TradeDateField(
                  label: 'Fecha',
                  value: _investedOn,
                  onChanged: (value) => setState(() => _investedOn = value),
                ),
                const SizedBox(height: AppSpacing.lg),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _adding ? null : () => _addInvestment(item),
                    child: const Text('Agregar inversión'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
