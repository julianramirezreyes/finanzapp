import 'package:finanzapp_v2/features/investment_tools/domain/dividend_option.dart';

/// Resultado del cálculo para una opción, todo expresado en COP.
class DividendResult {
  const DividendResult({
    required this.option,
    required this.priceCop,
    required this.annualDividendPerShareCop,
    required this.grossYieldPercent,
    required this.netYieldPercent,
    required this.shares,
    required this.invested,
    required this.leftover,
    required this.netAnnualIncome,
    required this.yearsToRecover,
    required this.missingUsdRate,
  });

  final DividendOption option;

  /// Precio de una acción convertido a COP.
  final double priceCop;

  /// Dividendo anual bruto por acción en COP.
  final double annualDividendPerShareCop;

  /// Rendimiento por dividendo bruto (antes de retención), en %.
  final double grossYieldPercent;

  /// Rendimiento por dividendo neto (después de retención), en %.
  final double netYieldPercent;

  /// Acciones enteras que alcanza a comprar el monto.
  final int shares;

  /// Dinero realmente invertido (acciones × precio).
  final double invested;

  /// Lo que sobra del monto tras comprar acciones enteras.
  final double leftover;

  /// Dividendo neto anual que generarían las acciones compradas.
  final double netAnnualIncome;

  /// Equivalente mensual del dividendo neto anual.
  double get netMonthlyIncome => netAnnualIncome / 12;

  /// Años para recuperar lo invertido solo con dividendos. Null si no genera.
  final double? yearsToRecover;

  /// La opción usa USD pero no hay tasa del dólar válida.
  final bool missingUsdRate;

  /// El monto no alcanza para una sola acción.
  bool get cannotAffordShare => !missingUsdRate && priceCop > 0 && shares == 0;
}

/// Lógica pura del Comparador de dividendos (sin Flutter ni estado).
///
/// Solo tiene en cuenta dividendos: no considera valorización del precio,
/// comisiones ni impuestos distintos a la retención indicada.
class DividendCalculator {
  const DividendCalculator();

  /// Convierte [value] expresado en [currency] a COP. Devuelve null si es USD
  /// y la tasa no es válida.
  double? toCop(double value, DividendCurrency currency, double usdRate) {
    switch (currency) {
      case DividendCurrency.cop:
        return value;
      case DividendCurrency.usd:
        if (usdRate <= 0) return null;
        return value * usdRate;
    }
  }

  DividendResult calculate({
    required DividendOption option,
    required double amountToInvest,
    required double usdRate,
  }) {
    final priceCop = toCop(option.price, option.priceCurrency, usdRate);
    final dividendCop = toCop(
      option.dividendPerPayment,
      option.dividendCurrency,
      usdRate,
    );
    final missingUsdRate = priceCop == null || dividendCop == null;

    final safePrice = missingUsdRate ? 0.0 : priceCop;
    final annualDividend = missingUsdRate
        ? 0.0
        : dividendCop * option.frequency.paymentsPerYear;
    final netFactor = 1 - (option.withholdingPercent.clamp(0, 100) / 100);

    final grossYield = safePrice > 0 ? annualDividend / safePrice * 100 : 0.0;
    final netYield = grossYield * netFactor;

    final amount = amountToInvest < 0 ? 0.0 : amountToInvest;
    // Pequeña tolerancia para que errores de coma flotante no quiten una
    // acción cuando el monto es exacto (ej. 4.000.000 / 4.000).
    final shares = safePrice > 0 ? (amount / safePrice + 1e-9).floor() : 0;
    final invested = shares * safePrice;
    final leftover = amount - invested;
    final netAnnualIncome = shares * annualDividend * netFactor;
    final yearsToRecover = netAnnualIncome > 0
        ? invested / netAnnualIncome
        : null;

    return DividendResult(
      option: option,
      priceCop: safePrice,
      annualDividendPerShareCop: annualDividend,
      grossYieldPercent: grossYield,
      netYieldPercent: netYield,
      shares: shares,
      invested: invested,
      leftover: leftover < 0 ? 0 : leftover,
      netAnnualIncome: netAnnualIncome,
      yearsToRecover: yearsToRecover,
      missingUsdRate: missingUsdRate,
    );
  }

  /// Calcula todas las opciones y las devuelve ordenadas según [sort].
  List<DividendResult> compare({
    required List<DividendOption> options,
    required double amountToInvest,
    required double usdRate,
    DividendSort sort = DividendSort.netAnnualIncome,
  }) {
    final results = options
        .map(
          (o) => calculate(
            option: o,
            amountToInvest: amountToInvest,
            usdRate: usdRate,
          ),
        )
        .toList();

    int byName(DividendResult a, DividendResult b) =>
        a.option.name.toLowerCase().compareTo(b.option.name.toLowerCase());

    switch (sort) {
      case DividendSort.netAnnualIncome:
        results.sort((a, b) {
          final c = b.netAnnualIncome.compareTo(a.netAnnualIncome);
          if (c != 0) return c;
          final y = b.netYieldPercent.compareTo(a.netYieldPercent);
          return y != 0 ? y : byName(a, b);
        });
      case DividendSort.yieldPercent:
        results.sort((a, b) {
          final c = b.netYieldPercent.compareTo(a.netYieldPercent);
          return c != 0 ? c : byName(a, b);
        });
      case DividendSort.name:
        results.sort(byName);
    }
    return results;
  }

  /// La opción que más dividendo neto anual genera con el monto. Null si
  /// ninguna genera nada.
  DividendResult? best(List<DividendResult> results) {
    DividendResult? top;
    for (final r in results) {
      if (r.netAnnualIncome <= 0) continue;
      if (top == null || r.netAnnualIncome > top.netAnnualIncome) top = r;
    }
    return top;
  }
}
