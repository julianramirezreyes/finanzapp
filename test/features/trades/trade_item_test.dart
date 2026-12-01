import 'package:finanzapp_v2/features/trades/domain/trade_item.dart';
import 'package:flutter_test/flutter_test.dart';

TradeItem _item({
  required String id,
  required String name,
  required double cost,
  DateTime? soldOn,
  double? salePrice,
  DateTime? purchasedOn,
}) {
  return TradeItem(
    id: id,
    name: name,
    cost: cost,
    purchasedOn: purchasedOn ?? DateTime(2026, 11, 3),
    soldOn: soldOn,
    salePrice: salePrice,
  );
}

void main() {
  test(
    'la ganancia resta todas las compras, también las que siguen en inventario',
    () {
      final totals = tradeTotals([
        _item(id: 'combo', name: 'Combo', cost: 2900000),
        _item(
          id: 'consola',
          name: 'Consola',
          cost: 0,
          soldOn: DateTime(2026, 11, 3),
          salePrice: 2400000,
        ),
        _item(
          id: 'juego',
          name: 'Juego',
          cost: 0,
          soldOn: DateTime(2026, 11, 3),
          salePrice: 200000,
        ),
      ]);

      expect(totals.spent, 2900000);
      expect(totals.received, 2600000);
      expect(totals.profit, -300000);
      expect(totals.averagePercent, isNull);
    },
  );

  test('el 10% propone el precio de venta y el 15% el de compra', () {
    expect(salePriceForPercent(cost: 100, percent: 10), closeTo(110, 0.001));
    expect(
      purchasePriceForPercent(targetSale: 2900000, percent: 15),
      closeTo(2900000 / 1.15, 0.001),
    );
    expect(profitPercent(cost: 100, sale: 110), 10);
    expect(profitPercent(cost: 0, sale: 200), isNull);
    expect(salePriceForPercent(cost: 100, percent: -100), isNull);
    expect(parseTradePercent('15%'), 15);
    expect(parseTradePercent('15,5'), 15.5);
    expect(formatTradePercent(10), '10%');
    expect(formatTradePercent(10.05), '10,1%');
  });

  test('el promedio ignora inventario y ventas sin costo', () {
    final average = averageSalePercent([
      _item(id: 'queda', name: 'Queda', cost: 500),
      _item(
        id: 'cero',
        name: 'Pieza',
        cost: 0,
        soldOn: DateTime(2026, 11, 3),
        salePrice: 200,
      ),
      _item(
        id: 'bien',
        name: 'Bien',
        cost: 100,
        soldOn: DateTime(2026, 11, 3),
        salePrice: 110,
      ),
      _item(
        id: 'mal',
        name: 'Mal',
        cost: 200,
        soldOn: DateTime(2026, 11, 3),
        salePrice: 150,
      ),
    ]);

    expect(average, closeTo((10 + (150 - 200) / 200 * 100) / 2, 0.001));
  });

  test(
    'el buscador filtra por nombre sin distinguir mayúsculas y respeta el filtro',
    () {
      final items = [
        _item(id: 'xbox', name: 'Xbox Series', cost: 2900000),
        _item(
          id: 'juego',
          name: 'Juego FIFA',
          cost: 0,
          soldOn: DateTime(2026, 11, 3),
          salePrice: 200000,
        ),
      ];

      final found = filterTrades(
        items,
        query: '  JUEGO ',
        filter: TradeListFilter.sold,
      );

      expect(found.map((item) => item.id), ['juego']);
      final parts = tradeNameParts('Juego FIFA', 'juego');
      expect(parts.first.text, 'Juego');
      expect(parts.first.match, isTrue);
    },
  );

  test('una inversión se suma a lo pagado y baja la ganancia', () {
    final item = TradeItem(
      id: 'pc',
      name: 'PC',
      cost: 3000000,
      purchasedOn: DateTime(2024, 10, 20),
      soldOn: DateTime(2026, 11, 3),
      salePrice: 4000000,
      investments: [
        TradeInvestment(
          id: 'fan',
          note: 'Ventiladores',
          amount: 80000,
          investedOn: DateTime(2026, 11, 3),
        ),
      ],
    );

    expect(item.totalCost, 3080000);
    expect(item.profit, 920000);
    expect(tradeTotals([item]).spent, 3080000);
  });

  test('18.04 dólares se guarda con centavos y pasa a pesos con la TRM', () {
    expect(formatTradeAmountInput('18.04', decimalDigits: 2), '18,04');
    expect(formatTradeAmountInput('18,04', decimalDigits: 2), '18,04');
    expect(formatTradeAmountInput('4150.74', decimalDigits: 2), '4.150,74');
    expect(parseTradeAmount('18,04'), 18.04);
    expect(copFromUsd(usd: 18.04, rate: 4000), 72160);
  });

  test('los pesos se escriben con puntos de miles', () {
    expect(formatTradeAmountInput('399990'), '399.990');
    expect(formatTradeAmountInput('2900000'), '2.900.000');
    expect(formatTradeAmountInput('399990,5'), '399.990,5');
    expect(parseTradeAmount(formatTradeAmountInput('399990')), 399990);
    final deleted = applyTradeAmountEdit(
      previous: '399.990',
      previousCursor: 4,
      incoming: '399990',
      incomingCursor: 3,
    );
    expect(deleted.text, '39.990');
    expect(deleted.cursor, 2);
  });

  test('2.900.000 y 0 se leen como pesos', () {
    expect(parseTradeAmount('2.900.000'), 2900000);
    expect(parseTradeAmount('0'), 0);
    expect(parseTradeAmount(''), isNull);
    expect(parseTradeAmount('-1'), -1);
  });

  test('el día de Bogotá cambia a las 05:00 UTC', () {
    expect(
      bogotaToday(DateTime.utc(2026, 11, 3, 4, 59)),
      DateTime(2026, 11, 2),
    );
    expect(bogotaToday(DateTime.utc(2026, 11, 3, 5)), DateTime(2026, 11, 3));
  });
}
