import 'drivers/http_user_driver.dart';
import 'drivers/supabase_user_driver.dart';
import 'user_contract.dart';

/// Runs the shared [UserRepository] contract against every implementation.
void main() {
  runUserContract(HttpUserDriver());
  runUserContract(SupabaseUserDriver());
}
