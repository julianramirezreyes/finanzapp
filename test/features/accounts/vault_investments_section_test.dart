import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/accounts/presentation/adjust_balance_sheet.dart';
import 'package:finanzapp_v2/features/transactions/data/transaction_repository.dart';
import 'package:finanzapp_v2/features/accounts/presentation/vault_screen.dart';
import 'package:finanzapp_v2/features/bank_movements/data/bank_movements_provider.dart';
import 'package:finanzapp_v2/features/bank_movements/domain/bank_movement.dart';
import 'package:finanzapp_v2/shared/ui/widgets/vault_empty_state.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fakes/fake_transaction_repository.dart';

const _accountId = 'acc-1';

Future<void> _pumpVault(
  WidgetTester tester, {
  required String type,
  List<Pocket> pockets = const [],
  List<VaultItem> items = const [],
  Size size = const Size(800, 1200),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        transactionRepositoryProvider.overrideWithValue(
          FakeTransactionRepository(),
        ),
        pocketsProvider(_accountId).overrideWith((ref) async => pockets),
        vaultDebtSummaryProvider(_accountId).overrideWith((ref) async => []),
        vaultItemsProvider(_accountId).overrideWith((ref) async => items),
        accountsListProvider.overrideWith(
          (ref) async => [
            Account(
              id: _accountId,
              name: 'Trii',
              type: type,
              balance: 500000,
              currency: 'COP',
            ),
          ],
        ),
        bankMovementsProvider(_accountId).overrideWith(
          (ref) async => const BankMovementsData(
            movements: [],
            context: BankContext(bankId: _accountId),
            cards: [],
          ),
        ),
      ],
      child: MaterialApp(
        locale: const Locale('es', 'CO'),
        supportedLocales: const [Locale('es', 'CO')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: VaultScreen(
          accountId: _accountId,
          accountName: 'Trii',
          accountType: type,
          accountBalance: 500000,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Pocket _pocket(String name, double balance) =>
    Pocket(id: 'p-$name', accountId: _accountId, name: name, balance: balance);

void main() {
  setUpAll(() async {
    await initializeDateFormatting('es_CO');
    // Fuente real (Roboto) en vez de la fuente de prueba, donde cada glifo
    // mide lo mismo que el tamaño de letra y los anchos no son realistas.
    final loader = FontLoader('Roboto');
    for (final f in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf']) {
      final bytes = File(
        '/workspace/tools/flutter-3.38.9/bin/cache/artifacts/material_fonts/$f',
      ).readAsBytesSync();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'cuenta de inversión con bóveda vacía muestra "Inversiones" encima de '
    '"Bóveda vacía" y abre "Nueva inversión"',
    (tester) async {
      await _pumpVault(tester, type: 'investment');

      expect(find.byType(VaultEmptyState), findsOneWidget);
      expect(find.text('Inversiones'), findsOneWidget);
      expect(find.text('Sin inversiones aún'), findsOneWidget);
      expect(find.text('Bolsillos'), findsNothing);
      expect(find.text('Sin bolsillos aún'), findsNothing);
      expect(find.byIcon(Icons.trending_up_rounded), findsWidgets);

      // Orden: Inversiones -> Bóveda vacía -> Movimientos.
      final investmentsY = tester.getTopLeft(find.text('Inversiones')).dy;
      final emptyY = tester.getTopLeft(find.byType(VaultEmptyState)).dy;
      final movementsY = tester.getTopLeft(find.text('Movimientos')).dy;
      expect(investmentsY, lessThan(emptyY));
      expect(emptyY, lessThan(movementsY));

      await tester.tap(find.byTooltip('Nueva inversión'));
      await tester.pumpAndSettle();
      expect(find.text('Nueva inversión'), findsOneWidget);
      expect(find.text('Ej: Acciones GEB, Bitcoin, CDT'), findsOneWidget);
    },
  );

  testWidgets('cuenta de ahorros con bóveda vacía muestra "Bolsillos" y '
      '"Sin bolsillos aún"', (tester) async {
    await _pumpVault(tester, type: 'savings');

    expect(find.byType(VaultEmptyState), findsOneWidget);
    expect(find.text('Bolsillos'), findsOneWidget);
    expect(find.text('Sin bolsillos aún'), findsOneWidget);
    expect(find.text('Inversiones'), findsNothing);

    await tester.tap(find.byTooltip('Nuevo Bolsillo'));
    await tester.pumpAndSettle();
    expect(find.text('Nuevo Bolsillo'), findsOneWidget);
  });

  testWidgets('inversión existente: diálogos de agregar, retirar y eliminar', (
    tester,
  ) async {
    await _pumpVault(
      tester,
      type: 'investment',
      pockets: [_pocket('Acciones GEB', 200000)],
    );
    expect(find.text('Acciones GEB'), findsOneWidget);

    await tester.tap(find.byTooltip('Agregar'));
    await tester.pumpAndSettle();
    expect(find.text('Invertir en Acciones GEB'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Retirar'));
    await tester.pumpAndSettle();
    expect(find.text('Retirar de inversión'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Editar'));
    await tester.pumpAndSettle();
    expect(find.text('Editar inversión'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Eliminar'));
    await tester.pumpAndSettle();
    expect(find.text('Eliminar inversión'), findsOneWidget);
    expect(
      find.text(
        '¿Eliminar inversión "Acciones GEB"? Su saldo volverá al disponible '
        'de la cuenta.',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'nombres como "Emergencias" caben en una línea en un teléfono angosto',
    (tester) async {
      await _pumpVault(
        tester,
        type: 'savings',
        pockets: [_pocket('Emergencias', 300000)],
        size: const Size(360, 800),
      );
      final title = find.text('Emergencias');
      expect(title, findsOneWidget);
      final size = tester.getSize(title);
      // Una sola línea (~20px de alto); antes se partía en "Emergencia" / "s".
      expect(size.height, lessThan(30));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Ajustar saldo: la nota dice "inversiones" en cuenta de '
      'inversión con inversiones', (tester) async {
    await _pumpVault(
      tester,
      type: 'investment',
      pockets: [_pocket('Bitcoin', 100000)],
    );
    await tester.tap(find.byKey(const Key('adjust-balance-button')));
    await tester.pumpAndSettle();
    expect(find.byType(AdjustBalanceSheet), findsOneWidget);
    expect(
      find.textContaining('Este saldo no incluye tus inversiones'),
      findsOneWidget,
    );
    expect(find.textContaining('bolsillos'), findsNothing);
  });

  testWidgets('Ajustar saldo: la nota sigue diciendo "bolsillos" en cuenta '
      'de ahorros', (tester) async {
    await _pumpVault(
      tester,
      type: 'savings',
      pockets: [_pocket('Emergencias', 100000)],
    );
    await tester.tap(find.byKey(const Key('adjust-balance-button')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Este saldo no incluye tus bolsillos'),
      findsOneWidget,
    );
  });
}
