import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/accounts/data/pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/accounts/presentation/vault_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fakes/fake_vault_repository.dart';

VaultItem _item(String id, String accountId) => VaultItem(
  id: id,
  accountId: accountId,
  title: 'Mi Item',
  data: '{}',
  isCard: false,
  createdAt: DateTime.utc(2026, 1, 1),
);

void _ignoreBenignListTileAssertion() {
  final previous = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    if (details.exceptionAsString().contains(
      'ListTile background color or ink splashes may be invisible',
    )) {
      return;
    }
    previous?.call(details);
  };
}

Future<({int itemFetches})> _pumpAndDelete(
  WidgetTester tester, {
  Object? deleteError,
}) async {
  _ignoreBenignListTileAssertion();
  const accountId = 'acc-1';
  const itemId = 'item-1';

  final repo = FakeVaultRepository(deleteError: deleteError);
  var itemFetches = 0;

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        vaultRepositoryProvider.overrideWithValue(repo),
        pocketsProvider(accountId).overrideWith((ref) async => []),
        vaultDebtSummaryProvider(accountId).overrideWith((ref) async => []),
        vaultItemsProvider(accountId).overrideWith((ref) async {
          itemFetches++;
          return [_item(itemId, accountId)];
        }),
      ],
      child: const MaterialApp(
        home: VaultScreen(accountId: accountId, accountName: 'Cuenta'),
      ),
    ),
  );
  await tester.pumpAndSettle();

  // Expand the item card to reveal the Editar / Eliminar actions.
  await tester.tap(find.text('Mi Item'));
  await tester.pumpAndSettle();

  // Tap the card's Eliminar action (icon button), which opens the confirm dialog.
  await tester.tap(find.byIcon(Icons.delete_outline));
  await tester.pumpAndSettle();

  // Confirm deletion in the dialog (the AlertDialog's "Eliminar" action).
  await tester.tap(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(TextButton, 'Eliminar'),
    ),
  );
  await tester.pumpAndSettle();

  return (itemFetches: itemFetches);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'delete blocked with 409 offers to settle & archive and does NOT invalidate '
    'the items list',
    (tester) async {
      final result = await _pumpAndDelete(
        tester,
        deleteError: const HasMovementsFailure(
          'No puedes eliminar una tarjeta con movimientos asociados',
        ),
      );

      // Instead of a dead-end message, the user is offered to settle & archive.
      expect(find.text('La tarjeta tiene movimientos'), findsOneWidget);
      expect(
        find.widgetWithText(TextButton, 'Saldar y archivar'),
        findsOneWidget,
      );
      // The list has not been invalidated yet (the user hasn't chosen).
      expect(result.itemFetches, 1);
    },
  );

  testWidgets(
    'delete failing for another reason shows the generic error snackbar and '
    'does NOT invalidate the items list',
    (tester) async {
      final result = await _pumpAndDelete(
        tester,
        deleteError: const NetworkFailure('sin conexion'),
      );

      expect(
        find.text('No se pudo eliminar el ítem. Intenta de nuevo.'),
        findsOneWidget,
      );
      expect(find.text('La tarjeta tiene movimientos'), findsNothing);
      expect(result.itemFetches, 1);
    },
  );

  testWidgets('clean delete invalidates the items list (refresh)', (
    tester,
  ) async {
    final result = await _pumpAndDelete(tester);

    // No error SnackBar.
    expect(
      find.text('No puedes eliminar una tarjeta con movimientos asociados'),
      findsNothing,
    );
    // The list was invalidated → re-fetched at least once more.
    expect(result.itemFetches, greaterThan(1));
  });
}
