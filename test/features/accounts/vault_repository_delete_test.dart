import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/accounts/data/http_vault_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_dio_adapter.dart';

void main() {
  group('HttpVaultRepository.deleteVaultItem (delete card 409)', () {
    test('maps the 409 to HasMovementsFailure', () async {
      // The backend uses Go's http.Error -> plain-text body with a newline.
      final adapter = FakeDioAdapter(
        statusCode: 409,
        responseText:
            'No puedes eliminar una tarjeta con movimientos asociados\n',
      );
      final repo = HttpVaultRepository(buildFakeDio(adapter));

      await expectLater(
        repo.deleteVaultItem('acc-1', 'card-1'),
        throwsA(
          isA<HasMovementsFailure>().having(
            (f) => f.message,
            'message',
            'No puedes eliminar una tarjeta con movimientos asociados',
          ),
        ),
      );
    });

    test('issues a DELETE to the vault item endpoint on success', () async {
      final adapter = FakeDioAdapter(statusCode: 204);
      final repo = HttpVaultRepository(buildFakeDio(adapter));

      await repo.deleteVaultItem('acc-1', 'card-1');

      expect(adapter.requests, hasLength(1));
      expect(adapter.lastRequest.method, 'DELETE');
      expect(adapter.lastRequest.path, '/accounts/acc-1/vault/card-1');
    });
  });
}
