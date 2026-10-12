import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:finanzapp_v2/core/network/dio_client.dart';
import 'package:finanzapp_v2/features/history/data/http_history_repository.dart';
import 'package:finanzapp_v2/features/history/domain/history_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:finanzapp_v2/features/history/domain/history_repository.dart';

final historyRepositoryProvider = Provider<HistoryRepository>((ref) {
  return switch (ref.watch(dataSourceFlagsProvider).of(RepoKey.history)) {
    DataSource.http => HttpHistoryRepository(ref.watch(dioProvider)),
    DataSource.supabase => throw UnimplementedError(
      'SupabaseHistoryRepository is not implemented yet (C8)',
    ),
  };
});
