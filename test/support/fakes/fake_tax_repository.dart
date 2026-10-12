import 'package:finanzapp_v2/features/tax/domain/tax_repository.dart';
import 'package:finanzapp_v2/features/tax/domain/tax_status.dart';

/// In-memory [TaxRepository] for UI tests: transport independent.
class FakeTaxRepository implements TaxRepository {
  FakeTaxRepository({this.status});

  final TaxStatus? status;
  final List<({int year, double value})> uvtUpdates = [];

  @override
  Future<TaxStatus> getTaxStatus(int year) async =>
      status ??
      TaxStatus(
        year: year,
        uvtValue: 0,
        categories: const [],
        shouldDeclare: false,
      );

  @override
  Future<void> updateUvtValue(int year, double newValue) async {
    uvtUpdates.add((year: year, value: newValue));
  }
}
