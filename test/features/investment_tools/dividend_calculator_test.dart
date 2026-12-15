import 'package:finanzapp_v2/features/investment_tools/domain/dividend_calculator.dart';
import 'package:finanzapp_v2/features/investment_tools/domain/dividend_option.dart';
import 'package:flutter_test/flutter_test.dart';

const geb = DividendOption(
  id: 'geb',
  name: 'GEB',
  price: 3000,
  priceCurrency: DividendCurrency.cop,
  dividendPerPayment: 100,
  dividendCurrency: DividendCurrency.cop,
  frequency: DividendFrequency.anual,
);

const nvdaco = DividendOption(
  id: 'nvdaco',
  name: 'NVDACO',
  price: 421360,
  priceCurrency: DividendCurrency.cop,
  dividendPerPayment: 0.25,
  dividendCurrency: DividendCurrency.usd,
  frequency: DividendFrequency.trimestral,
);

void main() {
  const calculator = DividendCalculator();

  group('DividendCalculator.calculate — ejemplo GEB vs NVDACO', () {
    test('GEB: 1.333 acciones → 133.300 COP/año (3,33 %)', () {
      final r = calculator.calculate(
        option: geb,
        amountToInvest: 4000000,
        usdRate: 4000,
      );
      expect(r.shares, 1333);
      expect(r.invested, 3999000);
      expect(r.leftover, 1000);
      expect(r.annualDividendPerShareCop, 100);
      expect(r.netAnnualIncome, 133300);
      expect(r.netMonthlyIncome, closeTo(11108.33, 0.01));
      expect(r.grossYieldPercent, closeTo(3.3333, 0.0001));
      expect(r.netYieldPercent, closeTo(3.3333, 0.0001));
      expect(r.yearsToRecover, closeTo(30.0, 0.001));
      expect(r.missingUsdRate, isFalse);
    });

    test('NVDACO: 9 acciones → 9 USD/año = 36.000 COP (≈0,95 %)', () {
      final r = calculator.calculate(
        option: nvdaco,
        amountToInvest: 4000000,
        usdRate: 4000,
      );
      expect(r.shares, 9);
      expect(r.invested, 3792240);
      expect(r.leftover, 207760);
      // 0,25 USD × 4 pagos = 1 USD por acción al año = 4.000 COP.
      expect(r.annualDividendPerShareCop, 4000);
      expect(r.netAnnualIncome, 36000);
      expect(r.netMonthlyIncome, 3000);
      expect(r.grossYieldPercent, closeTo(0.9493, 0.0001));
      expect(r.yearsToRecover, closeTo(105.34, 0.01));
    });
  });

  group('DividendCalculator.calculate — casos borde', () {
    test('la retención reduce el neto y el rendimiento neto', () {
      final r = calculator.calculate(
        option: nvdaco.copyWith(withholdingPercent: 15),
        amountToInvest: 4000000,
        usdRate: 4000,
      );
      expect(r.netAnnualIncome, closeTo(30600, 0.001));
      expect(r.grossYieldPercent, closeTo(0.9493, 0.0001));
      expect(r.netYieldPercent, closeTo(0.9493 * 0.85, 0.0001));
    });

    test('precio en USD se convierte con la tasa', () {
      final r = calculator.calculate(
        option: const DividendOption(
          id: 'ko',
          name: 'KO',
          price: 70,
          priceCurrency: DividendCurrency.usd,
          dividendPerPayment: 0.5,
          dividendCurrency: DividendCurrency.usd,
          frequency: DividendFrequency.trimestral,
        ),
        amountToInvest: 1000000,
        usdRate: 4000,
      );
      expect(r.priceCop, 280000);
      expect(r.shares, 3);
      expect(r.annualDividendPerShareCop, 8000);
      expect(r.netAnnualIncome, 24000);
    });

    test('mensual multiplica por 12 pagos', () {
      final r = calculator.calculate(
        option: geb.copyWith(
          dividendPerPayment: 10,
          frequency: DividendFrequency.mensual,
        ),
        amountToInvest: 3000,
        usdRate: 0,
      );
      expect(r.annualDividendPerShareCop, 120);
      expect(r.netAnnualIncome, 120);
    });

    test('sin tasa del dólar una opción en USD queda marcada y en cero', () {
      final r = calculator.calculate(
        option: nvdaco,
        amountToInvest: 4000000,
        usdRate: 0,
      );
      expect(r.missingUsdRate, isTrue);
      expect(r.netAnnualIncome, 0);
      expect(r.yearsToRecover, isNull);
      expect(r.cannotAffordShare, isFalse);
    });

    test('si el monto no alcanza para una acción no hay ingreso', () {
      final r = calculator.calculate(
        option: nvdaco,
        amountToInvest: 100000,
        usdRate: 4000,
      );
      expect(r.shares, 0);
      expect(r.cannotAffordShare, isTrue);
      expect(r.leftover, 100000);
      expect(r.netAnnualIncome, 0);
      expect(r.yearsToRecover, isNull);
      // El rendimiento % no depende del monto.
      expect(r.grossYieldPercent, closeTo(0.9493, 0.0001));
    });

    test('monto exacto no pierde acciones por coma flotante', () {
      final r = calculator.calculate(
        option: geb.copyWith(price: 0.1),
        amountToInvest: 0.3,
        usdRate: 0,
      );
      expect(r.shares, 3);
    });
  });

  group('DividendCalculator.compare / best', () {
    test('ordena por lo que más genera (por defecto)', () {
      final results = calculator.compare(
        options: [nvdaco, geb],
        amountToInvest: 4000000,
        usdRate: 4000,
      );
      expect(results.map((r) => r.option.name), ['GEB', 'NVDACO']);
      expect(calculator.best(results)!.option.id, 'geb');
    });

    test('ordena por rendimiento % y por nombre', () {
      final high = geb.copyWith(name: 'ALTA', price: 1000000);
      // ALTA: 0,01 % de rendimiento pero monto alcanza 4 acciones.
      final byYield = calculator.compare(
        options: [high, nvdaco, geb],
        amountToInvest: 4000000,
        usdRate: 4000,
        sort: DividendSort.yieldPercent,
      );
      expect(byYield.map((r) => r.option.name), ['GEB', 'NVDACO', 'ALTA']);

      final byName = calculator.compare(
        options: [nvdaco, geb, high],
        amountToInvest: 4000000,
        usdRate: 4000,
        sort: DividendSort.name,
      );
      expect(byName.map((r) => r.option.name), ['ALTA', 'GEB', 'NVDACO']);
    });

    test('best es null si ninguna opción genera dividendos', () {
      final results = calculator.compare(
        options: [nvdaco],
        amountToInvest: 1000,
        usdRate: 4000,
      );
      expect(calculator.best(results), isNull);
    });
  });

  test('DividendComparatorState se serializa y deserializa', () {
    const state = DividendComparatorState(
      amountToInvest: 4000000,
      usdRate: 4000,
      sort: DividendSort.yieldPercent,
      options: [geb, nvdaco],
    );
    final restored = DividendComparatorState.fromJson(state.toJson());
    expect(restored.amountToInvest, 4000000);
    expect(restored.usdRate, 4000);
    expect(restored.sort, DividendSort.yieldPercent);
    expect(restored.options.length, 2);
    expect(restored.options[1].dividendCurrency, DividendCurrency.usd);
    expect(restored.options[1].frequency, DividendFrequency.trimestral);
    expect(restored.options[1].dividendPerPayment, 0.25);
  });
}
