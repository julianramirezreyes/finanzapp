import 'package:finanzapp_v2/features/periods/data/http_period_repository.dart';
import 'package:finanzapp_v2/features/periods/domain/period.dart';
import 'package:finanzapp_v2/features/periods/domain/period_repository.dart';
import 'package:finanzapp_v2/features/periods/domain/settlement.dart';

import '../../support/fake_dio_adapter.dart';
import '../period_contract.dart';

/// Drives [HttpPeriodRepository] through a [FakeDioAdapter] transport.
class HttpPeriodDriver implements PeriodContractDriver {
  @override
  String get name => 'HttpPeriodRepository';

  @override
  String? get skipReason => null;

  @override
  String? get lockedPeriodSkip =>
      'Accepted delta: Go treated a locked period as "not settled" and '
      'toggled it (bypassing the lock); Supabase answers FZ423.';

  @override
  String? get existingPeriodSkip =>
      'Accepted delta: Go answers 409 for an existing (household, year, '
      'month); Supabase create is idempotent.';

  PeriodRepository _repo(FakeDioAdapter adapter) =>
      HttpPeriodRepository(buildFakeDio(adapter));

  @override
  Future<PeriodRepository> withPeriods(List<Period> periods) async => _repo(
    FakeDioAdapter(
      statusCode: 200,
      responseList: periods.map(periodWireJson).toList(),
    ),
  );

  @override
  Future<PeriodRepository> withSettlement(Settlement settlement) async => _repo(
    FakeDioAdapter(
      statusCode: 200,
      responseJson: settlementWireJson(settlement),
    ),
  );

  @override
  Future<PeriodRepository> accepting() async =>
      _repo(FakeDioAdapter(statusCode: 200, responseJson: {}));

  @override
  Future<PeriodRepository> withExistingPeriod() async =>
      _repo(FakeDioAdapter(statusCode: 409, responseText: 'exists'));

  @override
  Future<PeriodRepository> lockedPeriod() async =>
      _repo(FakeDioAdapter(statusCode: 200, responseJson: {}));

  @override
  Future<PeriodRepository> forbidding() async =>
      _repo(FakeDioAdapter(statusCode: 403, responseText: 'forbidden'));

  @override
  Future<PeriodRepository> failing() async =>
      _repo(FakeDioAdapter(statusCode: 500, responseText: 'server error'));
}
