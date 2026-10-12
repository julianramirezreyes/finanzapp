import 'package:finanzapp_v2/features/household/domain/household_snapshot_repository.dart';

/// In-memory [HouseholdSnapshotRepository] for UI tests: transport independent.
class FakeHouseholdSnapshotRepository implements HouseholdSnapshotRepository {
  FakeHouseholdSnapshotRepository({this.snapshot = const {}, this.error});

  final Map<String, dynamic> snapshot;

  /// When set, every call throws it (e.g. `PeriodClosedFailure`).
  final Object? error;

  final List<({String householdId, int year, int month})> synced = [];
  final List<({String householdId, int year, int month})> cleared = [];
  final List<String> deletedItems = [];

  @override
  Future<String> syncSnapshot(String householdId, int year, int month) async {
    if (error != null) throw error!;
    synced.add((householdId: householdId, year: year, month: month));
    return 'snapshot-1';
  }

  @override
  Future<void> clearSnapshot(String householdId, int year, int month) async {
    if (error != null) throw error!;
    cleared.add((householdId: householdId, year: year, month: month));
  }

  @override
  Future<Map<String, dynamic>> getSnapshot(
    String householdId,
    int year,
    int month,
  ) async {
    if (error != null) throw error!;
    return snapshot;
  }

  @override
  Future<void> updateItem(
    String itemId,
    double amount,
    String description,
    bool isExcluded,
  ) async {
    if (error != null) throw error!;
  }

  @override
  Future<void> deleteItem(String itemId) async {
    if (error != null) throw error!;
    deletedItems.add(itemId);
  }
}
