import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/core/theme/app_typography.dart';
import 'package:finanzapp_v2/features/trades/data/official_trm.dart';
import 'package:finanzapp_v2/features/trades/data/trade_provider.dart';
import 'package:finanzapp_v2/features/trades/presentation/trade_fields.dart';
import 'package:finanzapp_v2/shared/ui/widgets/app_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

enum _SaleMode { inventory, create }

class TradeSaleScreen extends ConsumerStatefulWidget {
  const TradeSaleScreen({super.key});

  @override
  ConsumerState<TradeSaleScreen> createState() => _TradeSaleScreenState();
}

class _TradeSaleScreenState extends ConsumerState<TradeSaleScreen> {
  final _nameController = TextEditingController();
  final _costController = TextEditingController();
  final _referenceController = TextEditingController();
  final _priceController = TextEditingController();
  final _percentController = TextEditingController();
  final _rateController = TextEditingController();
  _SaleMode _mode = _SaleMode.inventory;
  String? _selectedId;
  late DateTime _soldOn;
  bool _saving = false;
  bool _syncLock = false;
  bool _referenceEdited = false;
  bool _usd = false;
  bool _rateEdited = false;
  bool _writingRate = false;
  bool _loadingRate = false;
  _SaleLink _driver = _SaleLink.none;
  List<TradeItem> _inventory = const [];

  @override
  void initState() {
    super.initState();
    _soldOn = bogotaToday();
    _referenceController.addListener(_onReferenceChanged);
    _priceController.addListener(_onPriceChanged);
    _percentController.addListener(_onPercentChanged);
    _costController.addListener(_fillReferenceFromCost);
    _rateController.addListener(() {
      if (_writingRate) return;
      _rateEdited = true;
      _fillReferenceFromCost();
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _costController.dispose();
    _referenceController.dispose();
    _priceController.dispose();
    _percentController.dispose();
    _rateController.dispose();
    super.dispose();
  }

  void _write(TextEditingController controller, String text) {
    if (controller.text == text) return;
    _syncLock = true;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _syncLock = false;
  }

  double? _activeCost(List<TradeItem> inventory) {
    if (_mode == _SaleMode.inventory) {
      return _selectedFrom(inventory)?.totalCost;
    }
    return _typedCostCop();
  }

  double? _typedCostCop() {
    final amount = parseTradeAmount(_costController.text);
    if (amount == null) return null;
    if (!_usd) return amount;
    final rate = parseTradeAmount(_rateController.text);
    if (rate == null || rate <= 0) return null;
    return copFromUsd(usd: amount, rate: rate);
  }

  Future<void> _setUsd(bool usd) async {
    if (usd == _usd) return;
    setState(() {
      _usd = usd;
      _rateEdited = false;
    });
    _fillReferenceFromCost();
    if (!usd) {
      _rateController.clear();
      return;
    }
    await _loadRate();
  }

  Future<void> _loadRate() async {
    if (_rateEdited && _rateController.text.trim().isNotEmpty) return;
    setState(() => _loadingRate = true);
    final rate = await fetchOfficialTrm(_soldOn);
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
    _fillReferenceFromCost();
    if (mounted) setState(() => _loadingRate = false);
  }

  void _onReferenceChanged() {
    if (_syncLock) return;
    _referenceEdited = true;
    _resyncLinked();
  }

  void _onPriceChanged() {
    if (_syncLock) return;
    _driver = _SaleLink.price;
    _applyPrice();
  }

  void _onPercentChanged() {
    if (_syncLock) return;
    _driver = _SaleLink.percent;
    _applyPercent();
  }

  void _fillReferenceFromCost() {
    if (_syncLock) return;
    if (!_referenceEdited) {
      final cost = _activeCost(_inventory);
      _write(
        _referenceController,
        cost == null ? '' : formatTradeAmountInput(cost.round().toString()),
      );
    }
    _resyncLinked();
  }

  void _resyncLinked() {
    if (_driver == _SaleLink.percent) {
      _applyPercent();
    } else if (_driver == _SaleLink.price) {
      _applyPrice();
    } else {
      setState(() {});
    }
  }

  /// Percent is the gain of the sale price over the reference. The reference
  /// starts as the cost and can be replaced with a published price.
  void _applyPrice() {
    final reference = parseTradeAmount(_referenceController.text);
    final price = parseTradeAmount(_priceController.text);
    final percent = reference == null || reference <= 0 || price == null
        ? null
        : profitPercent(cost: reference, sale: price);
    _write(_percentController, percent == null ? '' : _percentDigits(percent));
    setState(() {});
  }

  void _applyPercent() {
    final reference = parseTradeAmount(_referenceController.text);
    final percent = parseTradePercent(_percentController.text);
    if (reference == null || reference <= 0 || percent == null) {
      setState(() {});
      return;
    }
    final price = salePriceForPercent(cost: reference, percent: percent);
    if (price != null) {
      _write(
        _priceController,
        formatTradeAmountInput(price.round().toString()),
      );
    }
    setState(() {});
  }

  String _percentDigits(double percent) {
    final rounded = (percent * 10).round() / 10;
    if (rounded == rounded.roundToDouble()) return rounded.toInt().toString();
    return rounded.toStringAsFixed(1);
  }

  TradeItem? _selectedFrom(List<TradeItem> inventory) {
    for (final item in inventory) {
      if (item.id == _selectedId) return item;
    }
    return null;
  }

  double? _previewGain(List<TradeItem> inventory) {
    final price = parseTradeAmount(_priceController.text);
    if (price == null || price < 0) return null;
    if (_mode == _SaleMode.inventory) {
      final selected = _selectedFrom(inventory);
      if (selected == null) return null;
      return price - selected.totalCost;
    }
    final cost = parseTradeAmount(_costController.text);
    if (cost == null || cost < 0) return null;
    return price - cost;
  }

  Future<void> _save(List<TradeItem> inventory) async {
    final price = parseTradeAmount(_priceController.text);
    if (price == null || price < 0) {
      _message('El precio de venta tiene que ser cero o mayor');
      return;
    }
    final selected = _selectedFrom(inventory);
    final name = _nameController.text.trim();
    final cost = parseTradeAmount(_costController.text);
    if (_mode == _SaleMode.inventory && selected == null) {
      _message('Elige un producto del inventario');
      return;
    }
    if (_mode == _SaleMode.create && name.isEmpty) {
      _message('Ponle un nombre al producto');
      return;
    }
    if (_mode == _SaleMode.create && (cost == null || cost < 0)) {
      _message('El costo tiene que ser cero o mayor');
      return;
    }
    final rate = parseTradeAmount(_rateController.text);
    if (_mode == _SaleMode.create && _usd && (rate == null || rate <= 0)) {
      _message('Pon la TRM, los pesos por cada dólar');
      return;
    }

    final confirmed = await confirmTradePrice(
      context,
      title: '¿Lo vendiste a este precio?',
      message: 'Sale el precio que calculaste. Confírmalo o cámbialo.',
      initial: price,
    );
    if (confirmed == null || !mounted) return;

    setState(() => _saving = true);
    try {
      final repository = ref.read(tradeRepositoryProvider);
      if (_mode == _SaleMode.inventory) {
        await repository.sell(
          id: selected!.id,
          soldOn: _soldOn,
          salePrice: confirmed,
        );
      } else {
        final savedCost = _usd ? copFromUsd(usd: cost!, rate: rate!) : cost!;
        await repository.createSale(
          name: name,
          cost: savedCost,
          soldOn: _soldOn,
          salePrice: confirmed,
          currency: _usd ? 'USD' : 'COP',
          amountUsd: _usd ? cost : null,
          fxRate: _usd ? rate : null,
        );
      }
      ref.invalidate(tradeItemsProvider);
      if (mounted) context.pop();
    } catch (error) {
      if (mounted) _message('$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final itemsAsync = ref.watch(tradeItemsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Nueva venta')),
      body: itemsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Error: $error')),
        data: (items) {
          final inventory = items.where((item) => !item.isSold).toList();
          _inventory = inventory;
          return ListView(
            padding: scrollPaddingWithBottomInset(
              context,
              const EdgeInsets.all(AppSpacing.lg),
            ),
            children: [
              _ModeSwitch(
                mode: _mode,
                onChanged: (mode) {
                  setState(() => _mode = mode);
                  _fillReferenceFromCost();
                },
              ),
              const SizedBox(height: AppSpacing.lg),
              if (_mode == _SaleMode.inventory)
                _InventoryPicker(
                  items: inventory,
                  selectedId: _selectedId,
                  onSelected: (id) {
                    setState(() => _selectedId = id);
                    _fillReferenceFromCost();
                  },
                )
              else ...[
                Text(
                  'Para una pieza de un combo, el costo puede ser 0.',
                  style: AppTypography.bodySmall,
                ),
                const SizedBox(height: AppSpacing.md),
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
                      TradeCurrencySwitch(usd: _usd, onChanged: _setUsd),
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
                              : 'Pesos por cada dólar. El inventario queda en pesos.',
                          style: AppTypography.bodySmall.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                      const SizedBox(height: AppSpacing.lg),
                      TradeAmountField(
                        label: _usd ? 'Costo en dólares' : 'Costo',
                        controller: _costController,
                        decimalDigits: _usd ? 2 : 0,
                        prefixText: _usd ? 'US\$ ' : '\$ ',
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              TradeDateField(
                label: 'Fecha de venta',
                value: _soldOn,
                onChanged: (value) {
                  setState(() => _soldOn = value);
                  if (_usd) _loadRate();
                },
              ),
              const SizedBox(height: AppSpacing.lg),
              TradeAmountField(
                label: 'Precio de referencia',
                controller: _referenceController,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Sale el costo. Cámbialo por el precio publicado o lo que te ofrecen.',
                style: AppTypography.bodySmall.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              TradeAmountField(
                label: 'Precio de venta',
                controller: _priceController,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'En cuánto lo quieres vender. Si pones el porcentaje, se llena solo.',
                style: AppTypography.bodySmall.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              TradePercentField(
                controller: _percentController,
                enabled: (parseTradeAmount(_referenceController.text) ?? 0) > 0,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Es la ganancia del precio de venta sobre el de referencia.',
                style: AppTypography.bodySmall.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              TradeGainBanner(gain: _previewGain(inventory)),
              const SizedBox(height: AppSpacing.lg),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _saving ? null : () => _save(inventory),
                  child: const Text('Vender'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ModeSwitch extends StatelessWidget {
  final _SaleMode mode;
  final ValueChanged<_SaleMode> onChanged;

  const _ModeSwitch({required this.mode, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
        border: Border.all(color: context.border),
      ),
      child: Row(
        children: [
          _segment(context, 'Del inventario', _SaleMode.inventory),
          _segment(context, 'Crear en la venta', _SaleMode.create),
        ],
      ),
    );
  }

  Widget _segment(BuildContext context, String label, _SaleMode value) {
    final selected = mode == value;
    return Expanded(
      child: Material(
        color: selected ? AppColors.primary : context.surface,
        borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
          onTap: () => onChanged(value),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: AppTypography.labelLarge.copyWith(
                color: selected ? AppColors.textOnPrimary : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InventoryPicker extends StatelessWidget {
  final List<TradeItem> items;
  final String? selectedId;
  final ValueChanged<String> onSelected;

  const _InventoryPicker({
    required this.items,
    required this.selectedId,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final currency = NumberFormat.currency(
      locale: 'es_CO',
      symbol: '\$',
      decimalDigits: 0,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Elegir producto', style: AppTypography.titleSmall),
        const SizedBox(height: AppSpacing.sm),
        if (items.isEmpty)
          Text(
            'No tienes productos en inventario. Créalo en la venta.',
            style: AppTypography.bodySmall,
          )
        else
          for (final item in items) ...[
            AppCard(
              onTap: () => onSelected(item.id),
              child: Row(
                children: [
                  Icon(
                    item.id == selectedId
                        ? Icons.check_circle
                        : Icons.circle_outlined,
                    color: item.id == selectedId
                        ? AppColors.primary
                        : AppColors.textMuted,
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.name, style: AppTypography.titleSmall),
                        Text(
                          'Costo ${currency.format(item.cost)}',
                          style: AppTypography.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
      ],
    );
  }
}

enum _SaleLink { none, price, percent }
