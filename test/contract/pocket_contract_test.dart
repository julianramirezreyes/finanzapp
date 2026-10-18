import 'drivers/supabase_pocket_driver.dart';
import 'pocket_contract.dart';

/// Runs the shared [PocketRepository] contract against every implementation.
void main() {
  runPocketContract(SupabasePocketDriver());
}
