import 'drivers/http_history_driver.dart';
import 'drivers/supabase_history_driver.dart';
import 'history_contract.dart';

/// Runs the shared [HistoryRepository] contract against every implementation.
void main() {
  runHistoryContract(HttpHistoryDriver());
  runHistoryContract(SupabaseHistoryDriver());
}
