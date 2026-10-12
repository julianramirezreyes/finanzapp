import 'package:finanzapp_v2/features/accounts/data/http_account_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_dio_adapter.dart';

void main() {
  test('HttpAccountRepository.reorderAccounts posts the new order', () async {
    final adapter = FakeDioAdapter(statusCode: 200, responseJson: {});
    final repo = HttpAccountRepository(buildFakeDio(adapter));
    Account acc(String id) =>
        Account(id: id, name: id, type: 'cash', balance: 0, currency: 'COP');

    await repo.reorderAccounts([acc('acc-2'), acc('acc-1')]);

    expect(adapter.lastRequest.method, 'POST');
    expect(adapter.lastRequest.path, '/accounts/reorder');
    expect(adapter.lastRequest.body, [
      {'id': 'acc-2', 'order': 0},
      {'id': 'acc-1', 'order': 1},
    ]);
  });

  test('HttpAccountRepository.reorderAccounts wraps failures', () async {
    final adapter = FakeDioAdapter(statusCode: 500, responseJson: {});
    final repo = HttpAccountRepository(buildFakeDio(adapter));
    expect(() => repo.reorderAccounts([]), throwsException);
  });
}
