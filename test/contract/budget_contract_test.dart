import 'budget_contract.dart';
import 'drivers/http_budget_driver.dart';
import 'drivers/supabase_budget_driver.dart';

/// Runs the shared [BudgetRepository] contract against every implementation.
void main() {
  runBudgetContract(HttpBudgetDriver());
  runBudgetContract(SupabaseBudgetDriver());
}
