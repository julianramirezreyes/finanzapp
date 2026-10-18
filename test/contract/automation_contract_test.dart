import 'automation_contract.dart';
import 'drivers/supabase_automation_driver.dart';

/// Runs the shared [AutomationRepository] contract against every
/// implementation.
void main() {
  runAutomationContract(SupabaseAutomationDriver());
}
