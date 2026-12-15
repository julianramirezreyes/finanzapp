import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

/// Formatos de número del Comparador de dividendos, alineados con el resto de
/// la app (es_CO: "32.468.120 $").
class InvestmentFormat {
  InvestmentFormat._();

  static final NumberFormat _cop = NumberFormat.currency(
    symbol: '\$',
    decimalDigits: 0,
    locale: 'es_CO',
  );

  static final NumberFormat _percent = NumberFormat('#,##0.00', 'es_CO');
  static final NumberFormat _decimal = NumberFormat('#,##0.####', 'es_CO');
  static final NumberFormat _oneDecimal = NumberFormat('#,##0.0', 'es_CO');
  static final NumberFormat _integer = NumberFormat('#,##0', 'es_CO');

  /// "133.300 $"
  static String cop(num value) => _cop.format(value);

  /// "0,25 USD" / "100 COP": valor tal como lo ingresó el usuario.
  static String withCurrency(num value, String currencyLabel) =>
      '${_decimal.format(value)} $currencyLabel';

  /// "3,33 %"
  static String percent(num value) => '${_percent.format(value)} %';

  /// "1.333"
  static String integer(num value) => _integer.format(value);

  /// "30,0"
  static String oneDecimal(num value) => _oneDecimal.format(value);

  /// "0,25" / "4.000" (para precargar campos de texto).
  static String decimal(num value) => _decimal.format(value);
}

/// Convierte un número escrito al estilo colombiano a double: el punto separa
/// miles y la coma separa decimales ("4.000.000" → 4000000, "0,25" → 0.25).
/// Devuelve null si el texto no es un número válido.
double? parseLocalizedNumber(String input) {
  final cleaned = input
      .replaceAll(RegExp(r'[\s\$%]'), '')
      .replaceAll('USD', '')
      .replaceAll('COP', '')
      .replaceAll('.', '')
      .replaceAll(',', '.');
  if (cleaned.isEmpty) return null;
  return double.tryParse(cleaned);
}

/// Agrupa miles con punto mientras se escribe ("4000000" → "4.000.000"). Si
/// [allowDecimals] es true acepta una coma decimal ("0,25").
class ThousandsInputFormatter extends TextInputFormatter {
  ThousandsInputFormatter({this.allowDecimals = false, this.maxDecimals = 4});

  final bool allowDecimals;
  final int maxDecimals;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var text = newValue.text.replaceAll('.', '');
    if (!allowDecimals) text = text.replaceAll(',', '');
    if (text.isEmpty) return newValue.copyWith(text: '');

    final valid = allowDecimals
        ? RegExp('^\\d*(,\\d{0,$maxDecimals})?\$')
        : RegExp(r'^\d*$');
    if (!valid.hasMatch(text)) return oldValue;

    final parts = text.split(',');
    final integerPart = parts.first.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    final buffer = StringBuffer();
    for (var i = 0; i < integerPart.length; i++) {
      final fromEnd = integerPart.length - i;
      buffer.write(integerPart[i]);
      if (fromEnd > 1 && fromEnd % 3 == 1) buffer.write('.');
    }
    var formatted = buffer.toString();
    if (parts.length > 1) {
      final whole = formatted.isEmpty ? '0' : formatted;
      formatted = '$whole,${parts[1]}';
    }

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}
