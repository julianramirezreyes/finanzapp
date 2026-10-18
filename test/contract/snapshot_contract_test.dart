import 'drivers/supabase_snapshot_driver.dart';
import 'snapshot_contract.dart';

/// Runs the shared [HouseholdSnapshotRepository] contract against every
/// implementation.
void main() {
  runSnapshotContract(SupabaseSnapshotDriver());
}
