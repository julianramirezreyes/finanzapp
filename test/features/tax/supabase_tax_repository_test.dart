import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/tax/data/supabase_tax_repository.dart';
import 'package:finanzapp_v2/features/tax/data/tax_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';

/// The `fz_tax_aggregates` answer. Seeded thresholds come back as JSON
/// numbers such as `47065.00`; the SQL fallback as plain integers.
Map<String, dynamic> _snapshot({
  int year = 2026,
  Object? customUvt,
  Object uvt = 49799,
}) => {
  'year': year,
  'gross_income': 1022,
  'gross_assets': 805000,
  'cc_consumption': 150,
  'total_purchases': 550,
  'total_consignments': 1022,
  'movements': 2667,
  'thresholds': {
    'uvt_value': uvt,
    'gross_income_uvt': 1400,
    'gross_assets_uvt': 4500,
    'cc_consumption_uvt': 1400,
    'total_purchases_uvt': 1400,
    'total_transfers_uvt': 1400,
  },
  'custom_uvt_value': customUvt,
};

Future<(FakeSupabaseHttp, SupabaseTaxRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseTaxRepository(fake.client));
}

void main() {
  group('SupabaseTaxRepository.getTaxStatus', () {
    test(
      'calls fz_tax_aggregates with p_year only (identity is the JWT)',
      () async {
        final (fake, repo) = await _signedIn([FakeResponse.json(_snapshot())]);

        await repo.getTaxStatus(2026);

        expect(fake.requests, hasLength(1));
        expect(fake.lastRequest.method, 'POST');
        expect(fake.lastRequest.path, '/rest/v1/rpc/fz_tax_aggregates');
        expect(fake.lastRequest.json, {'p_year': 2026});
      },
    );

    test(
      'evaluates the snapshot into the TaxStatus the screen consumes',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.json(_snapshot(year: 2024, uvt: 47065.00)),
        ]);

        final status = await repo.getTaxStatus(2024);

        expect(status.year, 2024);
        expect(status.uvtValue, 47065);
        expect(status.shouldDeclare, isFalse);
        expect(status.categories, hasLength(5));
        expect(status.categories.first.category, 'Tope de Ingresos Brutos');
        expect(status.categories.first.currentValue, 1022);
        expect(status.categories.first.thresholdValue, 1400 * 47065);
        expect(status.categories.last.currentValue, 2667);
      },
    );

    test('a custom UVT in the snapshot overrides the default', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.json(_snapshot(customUvt: 40000.5)),
      ]);

      final status = await repo.getTaxStatus(2026);

      expect(status.uvtValue, 40000.5);
      expect(status.categories.first.thresholdValue, 1400 * 40000.5);
    });

    test('without a session it is Unauthenticated and sends nothing', () async {
      final fake = FakeSupabaseHttp();
      final repo = SupabaseTaxRepository(fake.client);

      await expectLater(
        repo.getTaxStatus(2026),
        throwsA(isA<UnauthenticatedFailure>()),
      );
      expect(fake.requests, isEmpty);
    });
  });

  group('SupabaseTaxRepository.updateUvtValue', () {
    test('calls fz_set_user_uvt with p_year and p_uvt_value only', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json({'year': 2026, 'uvt_value': 52000.5}),
      ]);

      await repo.updateUvtValue(2026, 52000.5);

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_set_user_uvt');
      expect(fake.lastRequest.json, {'p_year': 2026, 'p_uvt_value': 52000.5});
    });

    test('NaN and infinity are refused locally as ValidationFailure', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json({})]);

      await expectLater(
        repo.updateUvtValue(2026, double.nan),
        throwsA(isA<ValidationFailure>()),
      );
      await expectLater(
        repo.updateUvtValue(2026, double.infinity),
        throwsA(isA<ValidationFailure>()),
      );
      expect(fake.requests, isEmpty);
    });
  });

  group('SupabaseTaxRepository error mapping', () {
    test('FZ400 (year or UVT out of range) is ValidationFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          400,
          code: 'FZ400',
          message: 'El año debe estar entre 1900 y 2200',
        ),
      ]);

      await expectLater(
        repo.getTaxStatus(1800),
        throwsA(
          isA<ValidationFailure>().having(
            (f) => f.message,
            'message',
            'El año debe estar entre 1900 y 2200',
          ),
        ),
      );
    });

    test(
      'FZ400 on set UVT is ValidationFailure with the server message',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.error(
            400,
            code: 'FZ400',
            message: 'El valor de la UVT debe ser positivo',
          ),
        ]);

        await expectLater(
          repo.updateUvtValue(2026, -1),
          throwsA(isA<ValidationFailure>()),
        );
      },
    );

    test('FZ404 (profile not provisioned) is NotFoundFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          404,
          code: 'FZ404',
          message: 'Tu perfil aún no está disponible. Intenta de nuevo',
        ),
      ]);

      await expectLater(
        repo.updateUvtValue(2026, 50000),
        throwsA(isA<NotFoundFailure>()),
      );
    });

    test('FZ401 without a refreshable session is Unauthenticated', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(401, code: 'FZ401', message: 'Sesión expirada'),
      ]);

      await expectLater(
        repo.getTaxStatus(2026),
        throwsA(isA<UnauthenticatedFailure>()),
      );
    });

    test('offline is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
      ]);

      await expectLater(
        repo.getTaxStatus(2026),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('timeout is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(TimeoutException('slow')),
      ]);

      await expectLater(
        repo.updateUvtValue(2026, 50000),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('an unknown database error never leaks SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation finanzapp_user_tax_settings exploded',
        ),
      ]);

      await expectLater(
        repo.getTaxStatus(2026),
        throwsA(
          isA<UnknownFailure>().having(
            (f) => f.message,
            'message',
            isNot(contains('finanzapp_user_tax_settings')),
          ),
        ),
      );
    });

    test(
      'a malformed snapshot is an UnknownFailure, not a raw cast error',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.json({'year': 2026}),
        ]);

        await expectLater(repo.getTaxStatus(2026), throwsA(isA<DataFailure>()));
      },
    );
  });

  group('taxRepositoryProvider', () {
    test('supabase flag selects SupabaseTaxRepository', () {
      final fake = FakeSupabaseHttp();
      final container = ProviderContainer(
        overrides: [
          supabaseClientProvider.overrideWithValue(fake.client),
          dataSourceFlagsProvider.overrideWithValue(
            DataSourceFlags.resolve(all: '', byKey: {RepoKey.tax: 'supabase'}),
          ),
        ],
      );
      addTearDown(container.dispose);

      final TaxRepository repo = container.read(taxRepositoryProvider);

      expect(repo, isA<SupabaseTaxRepository>());
    });
  });
}
