import 'drivers/http_tax_driver.dart';
import 'drivers/supabase_tax_driver.dart';
import 'tax_contract.dart';

/// Runs the shared [TaxRepository] contract against every implementation.
void main() {
  runTaxContract(HttpTaxDriver());
  runTaxContract(SupabaseTaxDriver());
}
