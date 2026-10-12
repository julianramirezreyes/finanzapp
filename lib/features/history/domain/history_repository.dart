import 'package:finanzapp_v2/features/history/domain/personal_history_summary.dart';

/// Source-agnostic access to personal and yearly history.
abstract interface class HistoryRepository {
  Future<PersonalHistorySummary> getPersonalHistory({int? month, int? year});

  Future<YearlySummary> getYearlySummary({int? year});
}
