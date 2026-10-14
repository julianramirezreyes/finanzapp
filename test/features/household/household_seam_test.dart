import 'package:dio/dio.dart';
import 'package:finanzapp_v2/core/config/backend_config_provider.dart';
import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/features/household/data/household_repository.dart';
import 'package:finanzapp_v2/features/household/data/household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/household/data/http_household_repository.dart';
import 'package:finanzapp_v2/features/household/data/http_household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/household/data/supabase_household_repository.dart';
import 'package:finanzapp_v2/features/household/data/supabase_household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/periods/data/supabase_period_repository.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/periods/data/http_period_repository.dart';
import 'package:finanzapp_v2/features/periods/data/period_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_dio_adapter.dart';
import '../../support/fake_supabase_http.dart';
import '../../support/fakes/fake_household_repository.dart';
import '../../support/fakes/fake_household_snapshot_repository.dart';
import '../../support/fakes/fake_period_repository.dart';

class _FixedDioNotifier extends DioClientNotifier {
  _FixedDioNotifier(this._dio);
  final Dio _dio;
  @override
  Dio build() => _dio;
}

ProviderContainer _container({DataSourceFlags? flags}) {
  final adapter = FakeDioAdapter(statusCode: 200, responseList: []);
  final container = ProviderContainer(
    overrides: [
      dioProvider.overrideWith(() => _FixedDioNotifier(buildFakeDio(adapter))),
      if (flags != null) dataSourceFlagsProvider.overrideWithValue(flags),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('default flags select the Http household implementations', () {
    final container = _container();
    final HouseholdRepository household = container.read(
      householdRepositoryProvider,
    );
    final HouseholdSnapshotRepository snapshot = container.read(
      householdSnapshotRepositoryProvider,
    );
    final PeriodRepository period = container.read(periodRepositoryProvider);
    expect(household, isA<HttpHouseholdRepository>());
    expect(snapshot, isA<HttpHouseholdSnapshotRepository>());
    expect(period, isA<HttpPeriodRepository>());
  });

  test('one supabase flag selects all three Supabase implementations', () {
    final container = ProviderContainer(
      overrides: [
        supabaseClientProvider.overrideWithValue(FakeSupabaseHttp().client),
        dataSourceFlagsProvider.overrideWithValue(
          DataSourceFlags.resolve(
            all: '',
            byKey: {RepoKey.household: 'supabase'},
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    expect(
      container.read(householdRepositoryProvider),
      isA<SupabaseHouseholdRepository>(),
    );
    expect(
      container.read(householdSnapshotRepositoryProvider),
      isA<SupabaseHouseholdSnapshotRepository>(),
    );
    expect(
      container.read(periodRepositoryProvider),
      isA<SupabasePeriodRepository>(),
    );
  });

  test('fakes implement the interfaces without a transport', () async {
    final HouseholdRepository household = FakeHouseholdRepository();
    final HouseholdSnapshotRepository snapshot =
        FakeHouseholdSnapshotRepository();
    final PeriodRepository period = FakePeriodRepository();
    expect(await household.getMyHousehold(), isNull);
    expect(await snapshot.getSnapshot('h', 2026, 1), isEmpty);
    expect(await period.getPeriods('h'), isEmpty);
  });

  group('HttpHouseholdRepository.getMyHousehold', () {
    test('404 means "no household" and returns null', () async {
      final repo = HttpHouseholdRepository(
        buildFakeDio(FakeDioAdapter(statusCode: 404, responseText: 'none')),
      );
      expect(await repo.getMyHousehold(), isNull);
    });

    test('other failures are wrapped', () async {
      final repo = HttpHouseholdRepository(
        buildFakeDio(FakeDioAdapter(statusCode: 500, responseText: 'boom')),
      );
      expect(repo.getMyHousehold(), throwsException);
    });
  });

  group('HttpHouseholdSnapshotRepository', () {
    const closed = 'El periodo está liquidado y no admite cambios';

    HttpHouseholdSnapshotRepository repoWith(FakeDioAdapter adapter) =>
        HttpHouseholdSnapshotRepository(buildFakeDio(adapter));

    FakeDioAdapter conflict() =>
        FakeDioAdapter(statusCode: 409, responseJson: {'error': closed});

    test('409 on sync surfaces as PeriodClosedFailure', () async {
      await expectLater(
        repoWith(conflict()).syncSnapshot('h-1', 2026, 5),
        throwsA(
          isA<PeriodClosedFailure>().having(
            (f) => f.message,
            'message',
            closed,
          ),
        ),
      );
    });

    test(
      '409 on clear / updateItem / deleteItem surfaces as PeriodClosed',
      () async {
        final repo = repoWith(conflict());
        await expectLater(
          repo.clearSnapshot('h-1', 2026, 5),
          throwsA(isA<PeriodClosedFailure>()),
        );
        await expectLater(
          repo.updateItem('i-1', 10, 'x', false),
          throwsA(isA<PeriodClosedFailure>()),
        );
        await expectLater(
          repo.deleteItem('i-1'),
          throwsA(isA<PeriodClosedFailure>()),
        );
      },
    );

    test(
      'other mutation failures keep the generic wrapped Exception',
      () async {
        final repo = repoWith(
          FakeDioAdapter(statusCode: 500, responseText: 'x'),
        );
        await expectLater(
          repo.syncSnapshot('h-1', 2026, 5),
          throwsA(isNot(isA<DataFailure>())),
        );
      },
    );

    test(
      'getSnapshot 404 is a NotFoundFailure whose text still says 404',
      () async {
        final repo = repoWith(
          FakeDioAdapter(statusCode: 404, responseText: 'no'),
        );
        await expectLater(
          repo.getSnapshot('h-1', 2026, 5),
          throwsA(
            isA<NotFoundFailure>().having(
              (f) => f.toString(),
              'text',
              contains('404'),
            ),
          ),
        );
      },
    );

    test('syncSnapshot posts year and month and returns the id', () async {
      final adapter = FakeDioAdapter(
        statusCode: 200,
        responseJson: {'id': 's-9'},
      );
      final id = await repoWith(adapter).syncSnapshot('h-1', 2026, 5);
      expect(id, 's-9');
      expect(adapter.lastRequest.path, '/households/h-1/sync');
      expect(adapter.lastRequest.json, {'year': 2026, 'month': 5});
    });
  });

  group('HttpPeriodRepository', () {
    test('createPeriod posts year and month', () async {
      final adapter = FakeDioAdapter(statusCode: 200);
      await HttpPeriodRepository(
        buildFakeDio(adapter),
      ).createPeriod('h-1', 2026, 5);
      expect(adapter.lastRequest.method, 'POST');
      expect(adapter.lastRequest.path, '/households/h-1/periods');
      expect(adapter.lastRequest.json, {'year': 2026, 'month': 5});
    });
  });
}
