import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/household/domain/household_snapshot.dart';
import 'package:finanzapp_v2/features/household/domain/household_snapshot_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (RPC) implementation of [HouseholdSnapshotRepository].
///
/// * Sync, clear and get take the household, year and month (the Go routes
///   carried the household); update and delete of an item take ONLY the item
///   id, the household is derived from the item on the server.
/// * `fz_get_household_snapshot` answers `{snapshot, items}` with the key
///   names and number shapes `HouseholdSnapshot.fromJson` /
///   `HouseholdItem.fromJson` read (numerics as `num`, ISO UTC timestamps).
/// * `fz_sync_household_snapshot` answers the snapshot id as a JSON string.
///
/// Failures arrive as `DataFailure`s via `mapPostgrestError`: `FZ404` (the
/// month has no snapshot yet) is the documented `NotFoundFailure` of
/// [getSnapshot], `FZ423` (settled or locked period) a `PeriodClosedFailure`
/// on every mutation, `FZ403` (not an active member) a `ForbiddenFailure` and
/// `FZ400` (amount <= 0, year / month out of range) a `ValidationFailure`.
class SupabaseHouseholdSnapshotRepository
    implements HouseholdSnapshotRepository {
  SupabaseHouseholdSnapshotRepository(this._client);

  final SupabaseClient _client;

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, () async {
        requireSessionUserId(_client);
        return action();
      });

  Map<String, dynamic> _period(String householdId, int year, int month) => {
    'p_household_id': householdId,
    'p_year': year,
    'p_month': month,
  };

  @override
  Future<String> syncSnapshot(String householdId, int year, int month) =>
      _call(() async {
        final result = await _client.rpc<dynamic>(
          'fz_sync_household_snapshot',
          params: _period(householdId, year, month),
        );
        return result as String;
      });

  @override
  Future<void> clearSnapshot(String householdId, int year, int month) =>
      _call(() async {
        await _client.rpc<dynamic>(
          'fz_clear_household_snapshot',
          params: _period(householdId, year, month),
        );
      });

  @override
  Future<Map<String, dynamic>> getSnapshot(
    String householdId,
    int year,
    int month,
  ) => _call(() async {
    final result = await _client.rpc<dynamic>(
      'fz_get_household_snapshot',
      params: _period(householdId, year, month),
    );
    final data = Map<String, dynamic>.from(result as Map);
    return {
      'snapshot': HouseholdSnapshot.fromJson(
        Map<String, dynamic>.from(data['snapshot'] as Map),
      ),
      'items': ((data['items'] as List?) ?? const [])
          .map(
            (e) => HouseholdItem.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList(),
    };
  });

  @override
  Future<void> updateItem(
    String itemId,
    double amount,
    String description,
    bool isExcluded,
  ) async {
    // NaN and infinity cannot be serialized to JSON; the server rejects every
    // other invalid amount (FZ400).
    if (!amount.isFinite) {
      throw const ValidationFailure('El monto debe ser mayor a cero');
    }
    await _call(() async {
      await _client.rpc<dynamic>(
        'fz_update_household_item',
        params: {
          'p_item_id': itemId,
          'p_amount': amount,
          'p_description': description,
          'p_is_excluded': isExcluded,
        },
      );
    });
  }

  @override
  Future<void> deleteItem(String itemId) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_delete_household_item',
      params: {'p_item_id': itemId},
    );
  });
}
