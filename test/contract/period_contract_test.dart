import 'drivers/supabase_period_driver.dart';
import 'period_contract.dart';

/// Runs the shared [PeriodRepository] contract against every implementation.
void main() {
  runPeriodContract(SupabasePeriodDriver());
}
