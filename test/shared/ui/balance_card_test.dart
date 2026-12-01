import 'package:finanzapp_v2/shared/ui/widgets/balance_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

void main() {
  testWidgets('the eye hides the net worth and the cash line', (tester) async {
    final format = NumberFormat.currency(
      symbol: '\$',
      decimalDigits: 0,
      locale: 'es_CO',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BalanceCard(
            label: 'Tu Patrimonio Neto',
            amount: 1000000,
            secondaryLabel: 'Saldo en dinero',
            secondaryAmount: 250000,
            obscured: true,
            format: format,
          ),
        ),
      ),
    );

    expect(find.text('••••••'), findsNWidgets(2));
    expect(find.text('Saldo en dinero'), findsOneWidget);
    expect(find.textContaining('1.000.000'), findsNothing);
    expect(find.textContaining('250.000'), findsNothing);
  });
}
