import 'budget_config_contract.dart';
import 'drivers/supabase_budget_config_driver.dart';

/// Runs the shared [BudgetConfigRepository] contract against every
/// implementation.
void main() {
  runBudgetConfigContract(SupabaseBudgetConfigDriver());
}
