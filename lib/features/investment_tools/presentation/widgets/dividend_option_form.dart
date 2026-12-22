import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';
import 'package:finanzapp_v2/core/theme/app_typography.dart';
import 'package:finanzapp_v2/features/investment_tools/domain/dividend_option.dart';
import 'package:finanzapp_v2/features/investment_tools/presentation/helpers/investment_format.dart';
import 'package:flutter/material.dart';

/// Hoja inferior para agregar o editar una empresa del comparador.
/// Devuelve la opción guardada, o null si se cancela.
class DividendOptionForm extends StatefulWidget {
  const DividendOptionForm({super.key, this.initial});

  final DividendOption? initial;

  static Future<DividendOption?> show(
    BuildContext context, {
    DividendOption? initial,
  }) {
    return showModalBottomSheet<DividendOption>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => DividendOptionForm(initial: initial),
    );
  }

  @override
  State<DividendOptionForm> createState() => _DividendOptionFormState();
}

class _DividendOptionFormState extends State<DividendOptionForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _price;
  late final TextEditingController _dividend;
  late final TextEditingController _withholding;
  late DividendCurrency _priceCurrency;
  late DividendCurrency _dividendCurrency;
  late DividendFrequency _frequency;

  bool get _isEditing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    final o = widget.initial;
    _name = TextEditingController(text: o?.name ?? '');
    _price = TextEditingController(
      text: o == null ? '' : InvestmentFormat.decimal(o.price),
    );
    _dividend = TextEditingController(
      text: o == null ? '' : InvestmentFormat.decimal(o.dividendPerPayment),
    );
    _withholding = TextEditingController(
      text: InvestmentFormat.decimal(o?.withholdingPercent ?? 0),
    );
    _priceCurrency = o?.priceCurrency ?? DividendCurrency.cop;
    _dividendCurrency = o?.dividendCurrency ?? DividendCurrency.cop;
    _frequency = o?.frequency ?? DividendFrequency.trimestral;
  }

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _dividend.dispose();
    _withholding.dispose();
    super.dispose();
  }

  String? _required(String? v) =>
      (v == null || v.trim().isEmpty) ? 'Campo obligatorio' : null;

  String? _positive(String? v) {
    final value = parseLocalizedNumber(v ?? '');
    if (value == null) return 'Escribe un número';
    if (value <= 0) return 'Debe ser mayor a 0';
    return null;
  }

  String? _nonNegative(String? v) {
    final value = parseLocalizedNumber(v ?? '');
    if (value == null) return 'Escribe un número';
    if (value < 0) return 'No puede ser negativo';
    return null;
  }

  String? _percent(String? v) {
    final value = parseLocalizedNumber((v ?? '').isEmpty ? '0' : v!);
    if (value == null) return 'Escribe un número';
    if (value < 0 || value > 100) return 'Entre 0 y 100';
    return null;
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final option = DividendOption(
      id:
          widget.initial?.id ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      name: _name.text.trim().toUpperCase(),
      price: parseLocalizedNumber(_price.text)!,
      priceCurrency: _priceCurrency,
      dividendPerPayment: parseLocalizedNumber(_dividend.text)!,
      dividendCurrency: _dividendCurrency,
      frequency: _frequency,
      withholdingPercent: parseLocalizedNumber(
        _withholding.text.isEmpty ? '0' : _withholding.text,
      )!,
    );
    Navigator.of(context).pop(option);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.xl,
        0,
        AppSpacing.xl,
        AppSpacing.xl + bottomInset + systemBottomInset(context),
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _isEditing ? 'Editar empresa' : 'Agregar empresa',
                style: AppTypography.headlineSmall,
              ),
              const SizedBox(height: AppSpacing.xl),
              TextFormField(
                key: const Key('dividend-form-name'),
                controller: _name,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Empresa o ticker',
                  hintText: 'Ej: GEB, NVDACO',
                ),
                validator: _required,
              ),
              const SizedBox(height: AppSpacing.lg),
              _AmountWithCurrency(
                fieldKey: const Key('dividend-form-price'),
                controller: _price,
                label: 'Precio actual por acción',
                currency: _priceCurrency,
                onCurrencyChanged: (c) => setState(() => _priceCurrency = c),
                validator: _positive,
              ),
              const SizedBox(height: AppSpacing.lg),
              _AmountWithCurrency(
                fieldKey: const Key('dividend-form-dividend'),
                controller: _dividend,
                label: 'Dividendo por acción en cada pago',
                currency: _dividendCurrency,
                onCurrencyChanged: (c) => setState(() => _dividendCurrency = c),
                validator: _nonNegative,
              ),
              const SizedBox(height: AppSpacing.lg),
              DropdownButtonFormField<DividendFrequency>(
                key: const Key('dividend-form-frequency'),
                isExpanded: true,
                initialValue: _frequency,
                decoration: const InputDecoration(
                  labelText: 'Frecuencia de pago',
                ),
                items: [
                  for (final f in DividendFrequency.values)
                    DropdownMenuItem(value: f, child: Text(f.label)),
                ],
                onChanged: (f) {
                  if (f != null) setState(() => _frequency = f);
                },
              ),
              const SizedBox(height: AppSpacing.lg),
              TextFormField(
                key: const Key('dividend-form-withholding'),
                controller: _withholding,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [ThousandsInputFormatter(allowDecimals: true)],
                decoration: const InputDecoration(
                  labelText: '% retención',
                  helperText:
                      'Lo que te descuentan del dividendo (0 si no sabes)',
                  suffixText: '%',
                ),
                validator: _percent,
              ),
              const SizedBox(height: AppSpacing.xxl),
              ElevatedButton(
                key: const Key('dividend-form-save'),
                onPressed: _save,
                child: Text(_isEditing ? 'Guardar cambios' : 'Agregar'),
              ),
              const SizedBox(height: AppSpacing.sm),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  'Cancelar',
                  style: AppTypography.labelLarge.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Campo numérico con selector de moneda COP/USD al lado.
class _AmountWithCurrency extends StatelessWidget {
  const _AmountWithCurrency({
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.currency,
    required this.onCurrencyChanged,
    required this.validator,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String label;
  final DividendCurrency currency;
  final ValueChanged<DividendCurrency> onCurrencyChanged;
  final FormFieldValidator<String> validator;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          key: fieldKey,
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [ThousandsInputFormatter(allowDecimals: true)],
          decoration: InputDecoration(
            labelText: label,
            suffixText: currency.label,
          ),
          validator: validator,
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Text('Moneda', style: AppTypography.bodyMedium),
            const SizedBox(width: AppSpacing.md),
            SegmentedButton<DividendCurrency>(
              key: fieldKey is ValueKey<String>
                  ? Key('${(fieldKey as ValueKey<String>).value}-currency')
                  : null,
              showSelectedIcon: false,
              segments: [
                for (final c in DividendCurrency.values)
                  ButtonSegment(value: c, label: Text(c.label)),
              ],
              selected: {currency},
              onSelectionChanged: (s) => onCurrencyChanged(s.first),
            ),
          ],
        ),
      ],
    );
  }
}
