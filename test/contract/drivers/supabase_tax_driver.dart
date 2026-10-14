import 'package:finanzapp_v2/features/tax/data/supabase_tax_repository.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_repository.dart';

import '../../support/fake_supabase_http.dart';
import '../tax_contract.dart';

/// Drives [SupabaseTaxRepository] through a [FakeSupabaseHttp] transport.
class SupabaseTaxDriver implements TaxContractDriver {
  @override
  String get name => 'SupabaseTaxRepository';

  @override
  String? get skipReason => null;

  @override
  String? get shouldDeclareWithCustomUvtSkip => null;

  Future<TaxRepository> _repo(FakeResponse reply) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs('u-session');
    return SupabaseTaxRepository(fake.client);
  }

  /// The `fz_tax_aggregates` snapshot for [s].
  @override
  Future<TaxRepository> withScenario(TaxScenario s) => _repo(
    FakeResponse.json({
      'year': s.year,
      'gross_income': s.grossIncome,
      'gross_assets': s.grossAssets,
      'cc_consumption': s.ccConsumption,
      'total_purchases': s.totalPurchases,
      'total_consignments': 0,
      'movements': s.movements,
      'thresholds': {
        'uvt_value': s.uvt,
        'gross_income_uvt': s.grossIncomeUvt,
        'gross_assets_uvt': s.grossAssetsUvt,
        'cc_consumption_uvt': s.ccConsumptionUvt,
        'total_purchases_uvt': s.totalPurchasesUvt,
        'total_transfers_uvt': s.totalTransfersUvt,
      },
      'custom_uvt_value': s.customUvt,
    }),
  );

  @override
  Future<TaxRepository> accepting() =>
      _repo(FakeResponse.json({'year': 2026, 'uvt_value': 52000}));

  @override
  Future<TaxRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
