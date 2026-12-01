import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/core/theme/app_typography.dart';
import 'package:finanzapp_v2/features/trades/data/trade_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

class TradeDateField extends StatelessWidget {
  final String label;
  final DateTime value;
  final ValueChanged<DateTime> onChanged;

  const TradeDateField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final labelText = DateFormat('d MMM yyyy', 'es_CO').format(value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTypography.labelLarge),
        const SizedBox(height: AppSpacing.sm),
        Material(
          color: context.surface,
          borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: value,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
                locale: const Locale('es', 'CO'),
              );
              if (picked != null) {
                onChanged(DateTime(picked.year, picked.month, picked.day));
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.md,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                border: Border.all(color: context.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(labelText, style: AppTypography.bodyLarge),
                  ),
                  const Icon(Icons.calendar_today_outlined, size: 18),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

InputDecoration tradeInputDecoration(
  BuildContext context, {
  String? prefixText,
}) {
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
    borderSide: BorderSide(color: context.border),
  );
  return InputDecoration(
    prefixText: prefixText,
    filled: true,
    fillColor: context.surface,
    border: border,
    enabledBorder: border,
    focusedBorder: border.copyWith(
      borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
    ),
  );
}

class TradeAmountField extends StatelessWidget {
  final String label;
  final TextEditingController controller;

  /// When true, the keyboard stays down until the person taps the price.
  /// Used by the confirm dialog, which was opening the keyboard by itself.
  final bool deferKeyboard;

  /// 2 keeps cents (`18,04`). 0 is whole pesos.
  final int decimalDigits;

  final String prefixText;

  const TradeAmountField({
    super.key,
    required this.label,
    required this.controller,
    this.deferKeyboard = false,
    this.decimalDigits = 0,
    this.prefixText = '\$ ',
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTypography.labelLarge),
        const SizedBox(height: AppSpacing.sm),
        if (deferKeyboard)
          _DeferredAmountInput(
            controller: controller,
            decimalDigits: decimalDigits,
            prefixText: prefixText,
          )
        else
          TextField(
            controller: controller,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              TradeAmountInputFormatter(decimalDigits: decimalDigits),
            ],
            decoration: tradeInputDecoration(context, prefixText: prefixText),
          ),
      ],
    );
  }
}

class _DeferredAmountInput extends StatefulWidget {
  final TextEditingController controller;
  final int decimalDigits;
  final String prefixText;

  const _DeferredAmountInput({
    required this.controller,
    required this.decimalDigits,
    required this.prefixText,
  });

  @override
  State<_DeferredAmountInput> createState() => _DeferredAmountInputState();
}

class _DeferredAmountInputState extends State<_DeferredAmountInput> {
  final _focusNode = FocusNode();
  bool _editing = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _activate() {
    if (_editing) return;
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      focusNode: _focusNode,
      readOnly: !_editing,
      showCursor: _editing,
      onTap: _activate,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        TradeAmountInputFormatter(decimalDigits: widget.decimalDigits),
      ],
      decoration: tradeInputDecoration(context, prefixText: widget.prefixText),
    );
  }
}

class TradeAmountInputFormatter extends TextInputFormatter {
  final int decimalDigits;

  const TradeAmountInputFormatter({this.decimalDigits = 0});

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final edited = applyTradeAmountEdit(
      previous: oldValue.text,
      previousCursor: oldValue.selection.extentOffset,
      incoming: newValue.text,
      incomingCursor: newValue.selection.extentOffset,
      decimalDigits: decimalDigits,
    );
    return TextEditingValue(
      text: edited.text,
      selection: TextSelection.collapsed(offset: edited.cursor),
    );
  }
}

class TradePercentField extends StatelessWidget {
  final TextEditingController controller;
  final bool enabled;
  final String disabledHint;

  const TradePercentField({
    super.key,
    required this.controller,
    this.enabled = true,
    this.disabledHint = 'Sin precio de referencia no hay porcentaje',
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Porcentaje', style: AppTypography.labelLarge),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: controller,
          enabled: enabled,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          decoration: tradeInputDecoration(
            context,
          ).copyWith(suffixText: '%', hintText: enabled ? null : disabledHint),
        ),
      ],
    );
  }
}

/// Asks for the final price. [initial] is already filled in; the person can
/// change it before confirming. Returns null if they cancel.
Future<double?> confirmTradePrice(
  BuildContext context, {
  required String title,
  required String message,
  required double initial,
  int decimalDigits = 0,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showDialog<double>(
    context: context,
    builder: (context) => _ConfirmTradePriceDialog(
      title: title,
      message: message,
      initial: initial,
      decimalDigits: decimalDigits,
    ),
  );
}

class _ConfirmTradePriceDialog extends StatefulWidget {
  final String title;
  final String message;
  final double initial;
  final int decimalDigits;

  const _ConfirmTradePriceDialog({
    required this.title,
    required this.message,
    required this.initial,
    required this.decimalDigits,
  });

  @override
  State<_ConfirmTradePriceDialog> createState() =>
      _ConfirmTradePriceDialogState();
}

class _ConfirmTradePriceDialogState extends State<_ConfirmTradePriceDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    final text = widget.decimalDigits == 0
        ? formatTradeAmountInput(widget.initial.round().toString())
        : formatTradeAmountInput(
            widget.initial.toStringAsFixed(widget.decimalDigits),
            decimalDigits: widget.decimalDigits,
          );
    _controller = TextEditingController(text: text);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _confirm() {
    final amount = parseTradeAmount(_controller.text);
    if (amount == null || amount < 0) return;
    Navigator.of(context).pop(amount);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.message, style: AppTypography.bodyMedium),
          const SizedBox(height: AppSpacing.lg),
          TradeAmountField(
            label: 'Precio',
            controller: _controller,
            deferKeyboard: true,
            decimalDigits: widget.decimalDigits,
            prefixText: widget.decimalDigits == 0 ? '\$ ' : 'US\$ ',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        ElevatedButton(onPressed: _confirm, child: const Text('Confirmar')),
      ],
    );
  }
}

class TradeCurrencySwitch extends StatelessWidget {
  final bool usd;
  final ValueChanged<bool> onChanged;

  const TradeCurrencySwitch({
    super.key,
    required this.usd,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppSpacing.chipRadius),
        border: Border.all(color: context.border),
      ),
      child: Row(
        children: [
          _segment(context, 'Pesos', false),
          _segment(context, 'Dólares', true),
        ],
      ),
    );
  }

  Widget _segment(BuildContext context, String label, bool value) {
    final selected = usd == value;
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

class TradeGainBanner extends StatelessWidget {
  final double? gain;

  const TradeGainBanner({super.key, required this.gain});

  @override
  Widget build(BuildContext context) {
    if (gain == null) return const SizedBox.shrink();
    final currency = NumberFormat.currency(
      locale: 'es_CO',
      symbol: '\$',
      decimalDigits: 0,
    );
    final positive = gain! >= 0;
    final color = positive ? AppColors.income : AppColors.expense;
    final label = positive
        ? 'Ganancia +${currency.format(gain)}'
        : 'Pérdida ${currency.format(gain!.abs())}';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: context.stateFill(color),
        borderRadius: BorderRadius.circular(AppSpacing.buttonRadius),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: AppTypography.titleSmall.copyWith(color: color),
      ),
    );
  }
}
