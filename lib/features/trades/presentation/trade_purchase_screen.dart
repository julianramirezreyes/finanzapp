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

class TradePurchaseScreen extends ConsumerStatefulWidget {
  const TradePurchaseScreen({super.key});

  @override
  ConsumerState<TradePurchaseScreen> createState() =>
      _TradePurchaseScreenState();
}

class _TradePurchaseScreenState extends ConsumerState<TradePurchaseScreen> {
  final _nameController = TextEditingController();
  final _referenceController = TextEditingController();
  final _buyController = TextEditingController();
  final _percentController = TextEditingController();
  final _rateController = TextEditingController();
  late DateTime _date;
  bool _saving = false;
  bool _syncLock = false;
  bool _usd = false;
  bool _rateEdited = false;
  bool _loadingRate = false;
  bool _writingRate = false;
  _CalcDriver _driver = _CalcDriver.none;

  @override
  void initState() {
    super.initState();
    _date = bogotaToday();
    _referenceController.addListener(_onReferenceChanged);
    _buyController.addListener(_onBuyChanged);
    _percentController.addListener(_onPercentChanged);
    _rateController.addListener(() {
      if (_writingRate) return;
      _rateEdited = true;
      setState(() {});
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _referenceController.dispose();
    _buyController.dispose();
    _percentController.dispose();
    _rateController.dispose();
    super.dispose();
  }

  int get _digits => _usd ? 2 : 0;

  String _moneyText(double value) {
    if (_usd) {
      return formatTradeAmountInput(value.toStringAsFixed(2), decimalDigits: 2);
    }
    return formatTradeAmountInput(value.round().toString());
  }

  Future<void> _setUsd(bool usd) async {
    if (usd == _usd) return;
    setState(() {
      _usd = usd;
      _rateEdited = false;
    });
    if (!usd) {
      _rateController.clear();
      return;
    }
    await _loadRate();
  }

  Future<void> _loadRate() async {
    if (_rateEdited && _rateController.text.trim().isNotEmpty) return;
    setState(() => _loadingRate = true);
    final rate = await fetchOfficialTrm(_date);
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
    setState(() => _loadingRate = false);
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

  void _onReferenceChanged() {
    if (_syncLock) return;
    if (_driver == _CalcDriver.percent) {
      _applyPercent();
    } else if (_driver == _CalcDriver.buy) {
      _applyBuy();
    } else {
      setState(() {});
    }
  }

  void _onBuyChanged() {
    if (_syncLock) return;
    _driver = _CalcDriver.buy;
    _applyBuy();
  }

  void _onPercentChanged() {
    if (_syncLock) return;
    _driver = _CalcDriver.percent;
    _applyPercent();
  }

  /// The reference is what the article is listed at. The buy price is what
  /// you would pay to earn [percent] if you later sold it at that reference.
  void _applyBuy() {
    final reference = parseTradeAmount(_referenceController.text);
    final buy = parseTradeAmount(_buyController.text);
    final percent =
        reference == null || reference <= 0 || buy == null || buy <= 0
        ? null
        : profitPercent(cost: buy, sale: reference);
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
    final buy = purchasePriceForPercent(
      targetSale: reference,
      percent: percent,
    );
    if (buy != null) _write(_buyController, _moneyText(buy));
    setState(() {});
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    final buy = parseTradeAmount(_buyController.text);
    final reference = parseTradeAmount(_referenceController.text);
    final initial = buy ?? reference;
    if (name.isEmpty) {
      _message('Ponle un nombre al producto');
      return;
    }
    if (initial == null || initial < 0) {
      _message('Pon el precio de referencia o el de compra');
      return;
    }
    final rate = parseTradeAmount(_rateController.text);
    if (_usd && (rate == null || rate <= 0)) {
      _message('Pon la TRM, los pesos por cada dólar');
      return;
    }
    final confirmed = await confirmTradePrice(
      context,
      title: '¿En cuánto lo compraste?',
      message: _usd
          ? 'Se guarda en dólares. En el inventario se ve en pesos.'
          : buy == null
          ? 'Sale el precio de referencia. Confírmalo o cámbialo.'
          : 'Sale el precio de compra. Confírmalo o cámbialo.',
      initial: initial,
      decimalDigits: _digits,
    );
    if (confirmed == null || !mounted) return;
    final cop = _usd ? copFromUsd(usd: confirmed, rate: rate!) : confirmed;
    setState(() => _saving = true);
    try {
      await ref
          .read(tradeRepositoryProvider)
          .createPurchase(
            name: name,
            cost: cop,
            purchasedOn: _date,
            currency: _usd ? 'USD' : 'COP',
            amountUsd: _usd ? confirmed : null,
            fxRate: _usd ? rate : null,
          );
      ref.invalidate(tradeItemsProvider);
      if (mounted) context.pop();
    } catch (error) {
      if (mounted) _message('$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  double? _copPreview() {
    final amount =
        parseTradeAmount(_buyController.text) ??
        parseTradeAmount(_referenceController.text);
    final rate = parseTradeAmount(_rateController.text);
    if (amount == null || rate == null || rate <= 0) return null;
    return copFromUsd(usd: amount, rate: rate);
  }

  String _pesos(double value) {
    return '\$ ${formatTradeAmountInput(value.round().toString())}';
  }

  String _percentDigits(double percent) {
    final rounded = (percent * 10).round() / 10;
    if (rounded == rounded.roundToDouble()) return rounded.toInt().toString();
    return rounded.toStringAsFixed(1);
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final reference = parseTradeAmount(_referenceController.text);
    return Scaffold(
      appBar: AppBar(title: const Text('Nueva compra')),
      body: ListView(
        padding: scrollPaddingWithBottomInset(
          context,
          const EdgeInsets.all(AppSpacing.lg),
        ),
        children: [
          Text(
            'La fecha la eliges tú. Al registrarla queda en hoy.',
            style: AppTypography.bodyMedium.copyWith(
              color: AppColors.textSecondary,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.lg),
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
                TradeDateField(
                  label: 'Fecha de compra',
                  value: _date,
                  onChanged: (value) {
                    setState(() => _date = value);
                    if (_usd) _loadRate();
                  },
                ),
                const SizedBox(height: AppSpacing.lg),
                TradeCurrencySwitch(usd: _usd, onChanged: _setUsd),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  _usd
                      ? 'Se guarda en dólares. En el inventario se ve en pesos.'
                      : 'El costo queda en pesos.',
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
                  label: 'Precio de referencia',
                  controller: _referenceController,
                  decimalDigits: _digits,
                  prefixText: _usd ? 'US\$ ' : '\$ ',
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'En cuánto está publicado o lo que te piden.',
                  style: AppTypography.bodySmall.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                TradeAmountField(
                  label: 'Precio de compra',
                  controller: _buyController,
                  decimalDigits: _digits,
                  prefixText: _usd ? 'US\$ ' : '\$ ',
                ),
                if (_usd && _copPreview() != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'En pesos ${_pesos(_copPreview()!)}',
                    style: AppTypography.titleSmall.copyWith(
                      color: AppColors.primary,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'En cuánto lo quieres comprar. Si pones el porcentaje, se llena solo.',
                  style: AppTypography.bodySmall.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                TradePercentField(
                  controller: _percentController,
                  enabled: (reference ?? 0) > 0,
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Es la ganancia si compras a tu precio y el de referencia es lo que vale.',
                  style: AppTypography.bodySmall.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _saving ? null : _save,
                    child: const Text('Comprar'),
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

enum _CalcDriver { none, buy, percent }
