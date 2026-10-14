import 'package:finanzapp_v2/features/tax/domain/tax_aggregates.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_status.dart';

/// Pure threshold evaluation (no I/O): turns the `fz_tax_aggregates` snapshot
/// into the [TaxStatus] the tax screen consumes, reproducing the Go
/// `TaxService.GetTaxStatus` arithmetic.
///
/// - Five categories, always in this order and with these names.
/// - Effective UVT: the custom value when it is greater than zero, else the
///   year's default.
/// - `limit = thresholdUvt * uvt`; `percentage = limit > 0 ? value / limit : 0`;
///   `isExceeded = value >= limit` (so a zero limit counts as exceeded).
/// - `shouldDeclare` is derived from the FINAL categories (any exceeded, after
///   the custom UVT). Go computed it with the default UVT and never refreshed
///   it when a custom UVT was applied; this is a decided, intentional delta.
TaxStatus evaluateTaxStatus(TaxAggregates aggregates) {
  final thresholds = aggregates.thresholds;
  final custom = aggregates.customUvtValue;
  final uvt = (custom != null && custom > 0) ? custom : thresholds.uvtValue;

  TaxCategoryProgress category(String name, double value, double thresholdUvt) {
    final limit = thresholdUvt * uvt;
    return TaxCategoryProgress(
      category: name,
      currentValue: value,
      thresholdValue: limit,
      percentage: limit > 0 ? value / limit : 0,
      isExceeded: value >= limit,
      thresholdUvt: thresholdUvt,
    );
  }

  final categories = <TaxCategoryProgress>[
    category(
      'Tope de Ingresos Brutos',
      aggregates.grossIncome,
      thresholds.grossIncomeUvt,
    ),
    category(
      'Tope de Patrimonio Bruto',
      aggregates.grossAssets,
      thresholds.grossAssetsUvt,
    ),
    category(
      'Tope de Compras y Consumos Totales',
      aggregates.totalPurchases,
      thresholds.totalPurchasesUvt,
    ),
    category(
      'Tope de Consumos mediante Tarjeta de Crédito',
      aggregates.ccConsumption,
      thresholds.ccConsumptionUvt,
    ),
    category(
      'Movimientos (Consignaciones, Depósitos o Inversiones)',
      aggregates.movements,
      thresholds.totalTransfersUvt,
    ),
  ];

  return TaxStatus(
    year: aggregates.year,
    uvtValue: uvt,
    categories: categories,
    shouldDeclare: categories.any((c) => c.isExceeded),
  );
}
