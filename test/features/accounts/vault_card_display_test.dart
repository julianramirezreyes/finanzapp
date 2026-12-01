import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('card number is grouped every four digits', () {
    expect(formatCardNumber('1234567890123456'), '1234 5678 9012 3456');
    expect(formatCardNumber('1234 5678 9012 3456'), '1234 5678 9012 3456');
    expect(formatCardNumber('123456573455322'), '1234 5657 3455 322');
  });

  test('expiry gains a slash when it was saved as four digits', () {
    expect(formatCardExpiry('0725'), '07/25');
    expect(formatCardExpiry('07/25'), '07/25');
    expect(formatCardExpiry('7/25'), '7/25');
  });
}
