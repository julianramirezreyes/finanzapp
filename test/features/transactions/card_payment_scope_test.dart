import 'package:finanzapp_v2/core/invalidation/data_invalidator.dart';
import 'package:finanzapp_v2/features/transactions/data/pay_credit_card_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('card payment scope is the union of transaction, balance and debt', () {
    expect(kCardPaymentScope, {
      DataMutation.txEffects,
      DataMutation.balanceEffects,
      DataMutation.debtEffects,
    });
    final providers = providersFor(kCardPaymentScope);
    expect(providers, containsAll(providersFor({DataMutation.txEffects})));
    expect(providers, containsAll(providersFor({DataMutation.debtEffects})));
  });
}
