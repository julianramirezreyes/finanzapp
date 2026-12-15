import 'package:finanzapp_v2/features/investment_tools/presentation/helpers/investment_format.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('InvestmentFormat', () {
    test('formatea pesos como el resto de la app', () {
      // Igual que NumberFormat.currency(symbol: '\$', locale: 'es_CO').
      final text = InvestmentFormat.cop(133300).replaceAll('\u00a0', ' ');
      expect(text, '133.300 \$');
    });

    test('porcentaje con coma decimal', () {
      expect(
        InvestmentFormat.percent(3.33333).replaceAll('\u00a0', ' '),
        '3,33 %',
      );
    });

    test('decimal para precargar campos', () {
      expect(InvestmentFormat.decimal(0.25), '0,25');
      expect(InvestmentFormat.decimal(421360), '421.360');
    });
  });

  group('parseLocalizedNumber', () {
    test('punto = miles, coma = decimales', () {
      expect(parseLocalizedNumber('4.000.000'), 4000000);
      expect(parseLocalizedNumber('0,25'), 0.25);
      expect(parseLocalizedNumber('421.360'), 421360);
      expect(parseLocalizedNumber('15 %'), 15);
    });

    test('texto inválido o vacío devuelve null', () {
      expect(parseLocalizedNumber(''), isNull);
      expect(parseLocalizedNumber('abc'), isNull);
    });
  });

  group('ThousandsInputFormatter', () {
    TextEditingValue apply(TextInputFormatter f, String text) => f
        .formatEditUpdate(TextEditingValue.empty, TextEditingValue(text: text));

    test('agrupa miles con punto', () {
      expect(apply(ThousandsInputFormatter(), '4000000').text, '4.000.000');
      expect(apply(ThousandsInputFormatter(), '1.0000').text, '10.000');
    });

    test('con decimales acepta coma', () {
      final f = ThousandsInputFormatter(allowDecimals: true);
      expect(apply(f, '0,25').text, '0,25');
      expect(apply(f, '4000,5').text, '4.000,5');
      expect(apply(f, ',5').text, '0,5');
    });

    test('rechaza letras', () {
      expect(apply(ThousandsInputFormatter(), '12a').text, '');
    });
  });
}
