import 'dart:async';
import 'dart:io';

import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart';
import 'package:finanzapp_v2/features/assets/data/asset_repository.dart';
import 'package:finanzapp_v2/features/assets/data/supabase_asset_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_supabase_http.dart';

const _uid = '11111111-1111-1111-1111-111111111111';
const _assetId = '44444444-4444-4444-4444-444444444444';

Map<String, dynamic> _row({String id = _assetId, num value = 45000000}) => {
  'id': id,
  'user_id': _uid,
  'name': 'Carro',
  'value': value,
  'type': 'vehicle',
  'is_taxable': true,
  'created_at': '2026-03-01T10:00:00+00:00',
  'updated_at': '2026-03-02T11:30:00+00:00',
};

Future<(FakeSupabaseHttp, SupabaseAssetRepository)> _signedIn(
  List<FakeResponse> replies,
) async {
  final fake = FakeSupabaseHttp();
  replies.forEach(fake.enqueue);
  await fake.signInAs(_uid);
  return (fake, SupabaseAssetRepository(fake.client));
}

void main() {
  group('SupabaseAssetRepository.getAssets', () {
    test('selects the assets of the session user, newest first', () async {
      final (fake, repo) = await _signedIn([
        FakeResponse.json([_row(), _row(id: 'a2', value: 1200.5)]),
      ]);

      final assets = await repo.getAssets();

      expect(fake.lastRequest.method, 'GET');
      expect(fake.lastRequest.path, '/rest/v1/finanzapp_assets');
      expect(
        fake.lastRequest.query['select'],
        'id,user_id,name,value,type,is_taxable,created_at,updated_at',
      );
      expect(fake.lastRequest.query['user_id'], 'eq.$_uid');
      expect(fake.lastRequest.query['order'], 'created_at.desc.nullslast');
      expect(assets.map((a) => a.id), [_assetId, 'a2']);
      expect(assets.first.value, 45000000);
      expect(assets.first.type, 'vehicle');
      expect(assets.first.isTaxable, isTrue);
      expect(assets.first.createdAt, DateTime.utc(2026, 3, 1, 10));
    });

    test('no assets is an empty list', () async {
      final (_, repo) = await _signedIn([FakeResponse.json([])]);

      expect(await repo.getAssets(), isEmpty);
    });
  });

  group('SupabaseAssetRepository writes', () {
    test('createAsset calls fz_create_asset', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

      await repo.createAsset('Carro', 45000000.5, 'vehicle', true);

      expect(fake.requests, hasLength(1));
      expect(fake.lastRequest.method, 'POST');
      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_create_asset');
      expect(fake.lastRequest.json, {
        'p_name': 'Carro',
        'p_value': 45000000.5,
        'p_type': 'vehicle',
        'p_is_taxable': true,
      });
    });

    test('updateAsset calls fz_update_asset with the id', () async {
      final (fake, repo) = await _signedIn([FakeResponse.json(_row())]);

      await repo.updateAsset(_assetId, 'Casa', 300, 'real_estate', false);

      expect(fake.lastRequest.path, '/rest/v1/rpc/fz_update_asset');
      expect(fake.lastRequest.json, {
        'p_id': _assetId,
        'p_name': 'Casa',
        'p_value': 300,
        'p_type': 'real_estate',
        'p_is_taxable': false,
      });
    });

    test('updating a missing or foreign id is a silent no-op', () async {
      final (_, repo) = await _signedIn([FakeResponse.json(null)]);

      await repo.updateAsset(_assetId, 'x', 1, 'other', true);
    });

    test(
      'deleteAsset calls fz_delete_asset and tolerates a missing id',
      () async {
        final (fake, repo) = await _signedIn([FakeResponse.json(null)]);

        await repo.deleteAsset(_assetId);

        expect(fake.lastRequest.path, '/rest/v1/rpc/fz_delete_asset');
        expect(fake.lastRequest.json, {'p_id': _assetId});
      },
    );

    test(
      'FZ400 (negative value) is a ValidationFailure with the message',
      () async {
        final (_, repo) = await _signedIn([
          FakeResponse.error(
            400,
            code: 'FZ400',
            message: 'El valor del activo no puede ser negativo',
          ),
        ]);

        await expectLater(
          repo.createAsset('x', -1, 'other', false),
          throwsA(
            isA<ValidationFailure>().having(
              (f) => f.message,
              'message',
              'El valor del activo no puede ser negativo',
            ),
          ),
        );
      },
    );

    test('FZ401 without a refreshable session is Unauthenticated', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(401, code: 'FZ401', message: 'Sesión expirada'),
      ]);

      await expectLater(
        repo.deleteAsset(_assetId),
        throwsA(isA<UnauthenticatedFailure>()),
      );
    });

    test('an unknown database error never leaks SQL text', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.error(
          500,
          code: 'XX000',
          message: 'relation finanzapp_assets exploded',
        ),
      ]);

      await expectLater(
        repo.updateAsset(_assetId, 'x', 1, 'other', true),
        throwsA(
          isA<UnknownFailure>().having(
            (f) => f.message,
            'message',
            isNot(contains('finanzapp_assets')),
          ),
        ),
      );
    });
  });

  group('SupabaseAssetRepository transport errors', () {
    test('offline is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(const SocketException('offline')),
      ]);

      await expectLater(repo.getAssets(), throwsA(isA<NetworkFailure>()));
    });

    test('timeout is NetworkFailure', () async {
      final (_, repo) = await _signedIn([
        FakeResponse.transportError(TimeoutException('slow')),
      ]);

      await expectLater(
        repo.createAsset('x', 1, 'other', false),
        throwsA(isA<NetworkFailure>()),
      );
    });
  });

  group('assetRepositoryProvider', () {
    test('supabase flag selects SupabaseAssetRepository', () {
      final container = ProviderContainer(
        overrides: [
          supabaseClientProvider.overrideWithValue(FakeSupabaseHttp().client),
          dataSourceFlagsProvider.overrideWithValue(
            DataSourceFlags.resolve(
              all: '',
              byKey: {RepoKey.assets: 'supabase'},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final AssetRepository repo = container.read(assetRepositoryProvider);

      expect(repo, isA<SupabaseAssetRepository>());
    });
  });
}
