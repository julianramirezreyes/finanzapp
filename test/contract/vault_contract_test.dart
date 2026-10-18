import 'drivers/supabase_vault_driver.dart';
import 'vault_contract.dart';

/// Runs the shared [VaultRepository] contract against every implementation.
void main() {
  runVaultContract(SupabaseVaultDriver());
}
