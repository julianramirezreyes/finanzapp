import 'drivers/http_household_driver.dart';
import 'drivers/supabase_household_driver.dart';
import 'household_contract.dart';

/// Runs the shared [HouseholdRepository] contract against every implementation.
void main() {
  runHouseholdContract(HttpHouseholdDriver());
  runHouseholdContract(SupabaseHouseholdDriver());
}
