import 'drivers/http_transaction_driver.dart';
import 'drivers/supabase_transaction_driver.dart';
import 'transaction_contract.dart';

/// Runs the shared [TransactionRepository] contract against every
/// implementation.
void main() {
  runTransactionContract(HttpTransactionDriver());
  runTransactionContract(SupabaseTransactionDriver());
}
