import 'package:finanzapp_v2/core/supabase/supabase_call.dart';
import 'package:finanzapp_v2/features/automation/domain/automation_repository.dart';
import 'package:finanzapp_v2/features/automation/domain/recurring_payment.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase (PostgREST + RPC) implementation of [AutomationRepository].
///
/// Reads: the pending list is `fz_pending_recurring_payments` (computed on the
/// Bogota day); the full list is an RLS-filtered SELECT that also filters the
/// owner explicitly (RLS is the ceiling, not the filter). The client has no
/// write privilege on the table: create, update, delete and execute go through
/// `fz_*` RPCs, which identify the caller from the JWT only.
///
/// Server failures arrive as `DataFailure`s via `mapPostgrestError`: `FZ409`
/// (payment not due or inactive) is a `ConflictFailure`, `FZ403` (foreign or
/// missing payment) a `ForbiddenFailure`, `FZ423` (household period already
/// settled) a `PeriodClosedFailure` and `FZ400` a `ValidationFailure`.
class SupabaseAutomationRepository implements AutomationRepository {
  SupabaseAutomationRepository(this._client);

  final SupabaseClient _client;

  static const _table = 'finanzapp_recurring_payments';

  /// Column list for the "all payments" read. `next_date` is the Go JSON key
  /// the model already parses; the column is `next_execution_date`.
  static const _columns =
      'id,account_id,vault_card_id,context,household_id,budget_id,category,description,'
      'amount,frequency,start_date,next_date:next_execution_date,'
      'is_auto_confirm,is_active';

  Future<T> _call<T>(Future<T> Function() action) =>
      supabaseCall(_client, action);

  @override
  Future<List<RecurringPayment>> getPendingPayments() => _call(() async {
    final result = await _client.rpc<dynamic>('fz_pending_recurring_payments');
    return _parseList(result);
  });

  @override
  Future<List<RecurringPayment>> getAllPayments() => _call(() async {
    final rows = await _client
        .from(_table)
        .select(_columns)
        .eq('user_id', requireSessionUserId(_client))
        .order('next_execution_date', ascending: true);
    return rows.map(_fromRow).toList();
  });

  /// The RPC answers the id of the created transaction; the interface (and
  /// the UI) only need to know it succeeded, and refresh from the lists.
  @override
  Future<void> executePayment(String id) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_execute_recurring_payment',
      params: {'p_id': id},
    );
  });

  @override
  Future<RecurringPayment> createPayment(RecurringPayment payment) =>
      _call(() async {
        final result = await _client.rpc<dynamic>(
          'fz_create_recurring_payment',
          params: {'p': payment.toJson()},
        );
        return _fromRow(Map<String, dynamic>.from(result as Map));
      });

  @override
  Future<RecurringPayment> updatePayment(RecurringPayment payment) =>
      _call(() async {
        final result = await _client.rpc<dynamic>(
          'fz_update_recurring_payment',
          params: {'p_id': payment.id, 'p': payment.toJson()},
        );
        return _fromRow(Map<String, dynamic>.from(result as Map));
      });

  @override
  Future<void> deletePayment(String id) => _call(() async {
    await _client.rpc<dynamic>(
      'fz_delete_recurring_payment',
      params: {'p_id': id},
    );
  });

  List<RecurringPayment> _parseList(dynamic result) {
    if (result is! List) return const [];
    return [
      for (final row in result) _fromRow(Map<String, dynamic>.from(row as Map)),
    ];
  }

  /// Builds the model from either wire shape. The table select answers plain
  /// `YYYY-MM-DD` dates (Go answered RFC 3339 midnight UTC, which `fromJson`
  /// reads as UTC), so bare dates are pinned to UTC midnight to give the same
  /// instants; null flags (nullable columns) read as false like Go's JSON.
  RecurringPayment _fromRow(Map<String, dynamic> row) {
    return RecurringPayment.fromJson({
      ...row,
      'start_date': _utcDate(row['start_date']),
      'next_date': _utcDate(row['next_date']),
      'is_auto_confirm': row['is_auto_confirm'] ?? false,
      'is_active': row['is_active'] ?? false,
    });
  }

  static final _bareDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static dynamic _utcDate(dynamic value) {
    if (value is String && _bareDate.hasMatch(value)) {
      return '${value}T00:00:00Z';
    }
    return value;
  }
}
