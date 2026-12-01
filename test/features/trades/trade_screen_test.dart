import 'package:finanzapp_v2/features/trades/data/trade_provider.dart';
import 'package:finanzapp_v2/features/trades/presentation/trade_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

void main() {
  final currency = NumberFormat.currency(
    locale: 'es_CO',
    symbol: '\$',
    decimalDigits: 0,
  );

  testWidgets(
    'los totales no cambian al buscar y Vendidos oculta el inventario',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tradeItemsProvider.overrideWith(
              (ref) async => [
                TradeItem(
                  id: 'xbox',
                  name: 'Xbox Series',
                  cost: 2900000,
                  purchasedOn: bogotaToday(),
                ),
                TradeItem(
                  id: 'juego',
                  name: 'Juego FIFA',
                  cost: 0,
                  purchasedOn: DateTime(2026, 11, 1),
                  soldOn: DateTime(2026, 11, 3),
                  salePrice: 200000,
                ),
                TradeItem(
                  id: 'consola',
                  name: 'Consola',
                  cost: 0,
                  purchasedOn: DateTime(2026, 11, 1),
                  soldOn: DateTime(2026, 11, 3),
                  salePrice: 2400000,
                ),
              ],
            ),
          ],
          child: const MaterialApp(home: TradeScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Compra y venta'), findsOneWidget);
      expect(find.text('Ganancia promedio —'), findsOneWidget);
      expect(find.text(currency.format(-300000)), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'juego');
      await tester.pumpAndSettle();

      expect(find.textContaining('Juego'), findsOneWidget);
      expect(find.textContaining('Xbox'), findsNothing);
      expect(find.text('1 resultado'), findsOneWidget);
      expect(find.text(currency.format(-300000)), findsOneWidget);

      await tester.tap(find.byTooltip('Limpiar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vendidos'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Xbox'), findsNothing);
      expect(find.textContaining('Consola'), findsOneWidget);
      expect(find.textContaining('Juego'), findsOneWidget);
    },
  );
}
