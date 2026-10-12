/// Source-agnostic access to the monthly household snapshot.
abstract interface class HouseholdSnapshotRepository {
  Future<String> syncSnapshot(String householdId, int year, int month);

  Future<void> clearSnapshot(String householdId, int year, int month);

  /// Returns `{'snapshot': HouseholdSnapshot, 'items': List<HouseholdItem>}`.
  /// Throws `NotFoundFailure` when the month has no snapshot yet.
  Future<Map<String, dynamic>> getSnapshot(
    String householdId,
    int year,
    int month,
  );

  Future<void> updateItem(
    String itemId,
    double amount,
    String description,
    bool isExcluded,
  );

  Future<void> deleteItem(String itemId);
}
