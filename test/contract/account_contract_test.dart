import 'account_contract.dart';
import 'drivers/http_account_driver.dart';

/// Runs the shared [AccountRepository] contract against every driver.
///
/// The Supabase driver does not exist yet (C2.b). It is registered here as a
/// pending variant so the gap is reported as skipped, never as a silent pass.
void main() {
  runAccountContract(HttpAccountDriver());
  runAccountContract(const PendingAccountDriver('SupabaseAccountRepository'));
}
