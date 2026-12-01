import 'package:finanzapp_v2/features/trades/data/trade_provider.dart';
import 'package:finanzapp_v2/features/trades/presentation/trade_purchase_screen.dart';
import 'package:finanzapp_v2/features/trades/presentation/trade_sale_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUp(() async {
    await initializeDateFormatting('es_CO');
  });

  testWidgets('en compra el porcentaje y el precio de compra se llenan solos', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: TradePurchaseScreen())),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(1), '1150000');
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(3), '15');
    await tester.pump();

    expect(_textAt(tester, 2), '1.000.000');
    expect(_textAt(tester, 3), '15');

    await tester.enterText(find.byType(TextField).at(2), '800000');
    await tester.pump();

    expect(_textAt(tester, 3), '43.8');
  });

  testWidgets('en venta el precio de referencia arranca en el costo', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tradeItemsProvider.overrideWith(
            (ref) async => [
              TradeItem(
                id: 'xbox',
                name: 'Xbox',
                cost: 100,
                purchasedOn: DateTime(2026, 11, 3),
              ),
            ],
          ),
        ],
        child: const MaterialApp(home: TradeSaleScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Xbox'));
    await tester.pumpAndSettle();

    expect(_textAt(tester, 0), '100');

    await tester.enterText(find.byType(TextField).at(2), '10');
    await tester.pump();
    expect(_textAt(tester, 1), '110');

    await tester.enterText(find.byType(TextField).at(0), '200');
    await tester.pump();
    expect(_textAt(tester, 1), '220');

    await tester.enterText(find.byType(TextField).at(1), '250');
    await tester.pump();
    expect(_textAt(tester, 2), '25');
  });
}

String _textAt(WidgetTester tester, int index) {
  return tester
      .widget<TextField>(find.byType(TextField).at(index))
      .controller!
      .text;
}
