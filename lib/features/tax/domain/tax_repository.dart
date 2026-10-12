import 'package:finanzapp_v2/features/tax/domain/tax_status.dart';

/// Source-agnostic access to tax status and UVT settings.
abstract interface class TaxRepository {
  Future<TaxStatus> getTaxStatus(int year);

  Future<void> updateUvtValue(int year, double newValue);
}
