import 'drivers/supabase_transaction_driver.dart';
import 'transaction_contract.dart';

/// Runs the shared [TransactionRepository] contract against every
/// implementation.
void main() {
  runTransactionContract(SupabaseTransactionDriver());
}
