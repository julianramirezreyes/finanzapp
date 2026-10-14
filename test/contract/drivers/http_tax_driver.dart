import 'package:finanzapp_v2/features/tax/data/http_tax_repository.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_repository.dart';

import '../../support/fake_dio_adapter.dart';
import '../tax_contract.dart';

/// Drives [HttpTaxRepository] through a [FakeDioAdapter] transport.
class HttpTaxDriver implements TaxContractDriver {
  @override
  String get name => 'HttpTaxRepository';

  @override
  String? get skipReason => null;

  /// Go computed `should_declare` with the default UVT and never refreshed it
  /// after applying a custom UVT; the Supabase implementation derives it from
  /// the final categories (user decision 2026-10-13, option b).
  @override
  String? get shouldDeclareWithCustomUvtSkip =>
      'Accepted delta: Go keeps should_declare from the DEFAULT UVT when a '
      'custom UVT is set; Supabase derives it from the final categories.';

  TaxRepository _repo(FakeDioAdapter adapter) =>
      HttpTaxRepository(buildFakeDio(adapter));

  @override
  Future<TaxRepository> withScenario(TaxScenario s) async =>
      _repo(FakeDioAdapter(statusCode: 200, responseJson: goTaxStatusJson(s)));

  @override
  Future<TaxRepository> accepting() async => _repo(
    FakeDioAdapter(
      statusCode: 200,
      responseJson: {'message': 'UVT value updated successfully'},
    ),
  );

  @override
  Future<TaxRepository> failing() async =>
      _repo(FakeDioAdapter(statusCode: 500, responseText: 'server error'));
}

/// An independent re-statement of Go's `GetTaxStatus` response for [s]
/// (including its `should_declare` quirk), used as the Http wire reply.
Map<String, dynamic> goTaxStatusJson(TaxScenario s) {
  final custom = s.customUvt;
  final effective = (custom != null && custom > 0) ? custom : s.uvt;
  final rows = <(String, double, double)>[
    ('Tope de Ingresos Brutos', s.grossIncome, s.grossIncomeUvt),
    ('Tope de Patrimonio Bruto', s.grossAssets, s.grossAssetsUvt),
    (
      'Tope de Compras y Consumos Totales',
      s.totalPurchases,
      s.totalPurchasesUvt,
    ),
    (
      'Tope de Consumos mediante Tarjeta de Crédito',
      s.ccConsumption,
      s.ccConsumptionUvt,
    ),
    (
      'Movimientos (Consignaciones, Depósitos o Inversiones)',
      s.movements,
      s.totalTransfersUvt,
    ),
  ];
  // Go: should_declare is set while building with the DEFAULT UVT.
  final shouldDeclare = rows.any((r) => r.$2 >= r.$3 * s.uvt);
  return {
    'year': s.year,
    'uvt_value': effective,
    'should_declare': shouldDeclare,
    'categories': [
      for (final r in rows)
        {
          'category': r.$1,
          'current_value': r.$2,
          'threshold_value': r.$3 * effective,
          'percentage': r.$3 * effective > 0 ? r.$2 / (r.$3 * effective) : 0.0,
          'is_exceeded': r.$2 >= r.$3 * effective,
          'threshold_uvt': r.$3,
        },
    ],
  };
}
