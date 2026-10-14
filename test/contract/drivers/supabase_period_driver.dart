import 'package:finanzapp_v2/features/periods/data/supabase_period_repository.dart';
import 'package:finanzapp_v2/features/periods/domain/period.dart';
import 'package:finanzapp_v2/features/periods/domain/period_repository.dart';
import 'package:finanzapp_v2/features/periods/domain/settlement.dart';

import '../../support/fake_supabase_http.dart';
import '../period_contract.dart';

/// Drives [SupabasePeriodRepository] through a [FakeSupabaseHttp] transport.
class SupabasePeriodDriver implements PeriodContractDriver {
  @override
  String get name => 'SupabasePeriodRepository';

  @override
  String? get skipReason => null;

  @override
  String? get lockedPeriodSkip => null;

  @override
  String? get existingPeriodSkip => null;

  Future<PeriodRepository> _repo(FakeResponse reply) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs('u-session');
    return SupabasePeriodRepository(fake.client);
  }

  @override
  Future<PeriodRepository> withPeriods(List<Period> periods) =>
      _repo(FakeResponse.json(periods.map(periodWireJson).toList()));

  @override
  Future<PeriodRepository> withSettlement(Settlement settlement) =>
      _repo(FakeResponse.json(settlementWireJson(settlement)));

  /// The mutations ignore the body.
  @override
  Future<PeriodRepository> accepting() => _repo(FakeResponse.json(null));

  @override
  Future<PeriodRepository> withExistingPeriod() => _repo(
    FakeResponse.json(
      periodWireJson(
        Period(
          id: 'p-may',
          householdId: 'h-1',
          year: 2026,
          month: 5,
          startDate: DateTime.utc(2026, 5, 1),
          endDate: DateTime.utc(2026, 5, 31),
          status: 'settled',
        ),
      ),
    ),
  );

  @override
  Future<PeriodRepository> lockedPeriod() => _repo(
    FakeResponse.error(
      423,
      code: 'FZ423',
      message: 'El periodo está bloqueado',
    ),
  );

  @override
  Future<PeriodRepository> forbidding() => _repo(
    FakeResponse.error(
      403,
      code: 'FZ403',
      message: 'No tienes acceso a este periodo',
    ),
  );

  @override
  Future<PeriodRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
