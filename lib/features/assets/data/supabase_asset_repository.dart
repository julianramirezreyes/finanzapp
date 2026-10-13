import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/assets/domain/asset.dart';
import 'package:finanzapp_v2/features/assets/domain/asset_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (PostgREST + RPC) implementation of [AssetRepository].
///
/// Reads filter by the session user explicitly (RLS is the ceiling, not the
/// filter). The client has no write privilege on the assets table: writes go
/// through `fz_create_asset`, `fz_update_asset` and `fz_delete_asset`, which
/// take the owner from the JWT. Update and delete of a missing or foreign id
/// are silent no-ops, exactly like the Go API.
class SupabaseAssetRepository implements AssetRepository {
  SupabaseAssetRepository(this._client);

  final SupabaseClient _client;

  static const _table = 'finanzapp_assets';
  static const _columns =
      'id,user_id,name,value,type,is_taxable,created_at,updated_at';

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);

  @override
  Future<List<Asset>> getAssets() => _call(() async {
    final rows = await _client
        .from(_table)
        .select(_columns)
        .eq('user_id', requireSessionUserId(_client))
        .order('created_at', ascending: false);
    return rows.map(Asset.fromJson).toList();
  });

  @override
  Future<void> createAsset(
    String name,
    double value,
    String type,
    bool isTaxable,
  ) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_create_asset',
      params: {
        'p_name': name,
        'p_value': value,
        'p_type': type,
        'p_is_taxable': isTaxable,
      },
    );
  });

  @override
  Future<void> updateAsset(
    String id,
    String name,
    double value,
    String type,
    bool isTaxable,
  ) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_update_asset',
      params: {
        'p_id': id,
        'p_name': name,
        'p_value': value,
        'p_type': type,
        'p_is_taxable': isTaxable,
      },
    );
  });

  @override
  Future<void> deleteAsset(String id) => _call(() async {
    await _client.rpc<dynamic>('fz_delete_asset', params: {'p_id': id});
  });
}
