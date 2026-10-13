import 'account_contract.dart';
import 'drivers/http_account_driver.dart';
import 'drivers/supabase_account_driver.dart';

/// Runs the shared [AccountRepository] contract against every implementation.
void main() {
  runAccountContract(HttpAccountDriver());
  runAccountContract(SupabaseAccountDriver());
}
