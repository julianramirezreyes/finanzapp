import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/accounts/presentation/vault_screen.dart';
import 'package:finanzapp_v2/features/bank_movements/data/bank_movements_provider.dart';
import 'package:finanzapp_v2/features/bank_movements/domain/bank_movement.dart';
import 'package:finanzapp_v2/features/transactions/data/transaction_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fakes/fake_pocket_repository.dart';
import '../../support/fakes/fake_transaction_repository.dart';

const _accountId = 'acc-1';

/// Bolsillos en memoria que imitan la migración 061: crear con saldo inicial
/// descuenta del disponible de la cuenta y rechaza si no alcanza.
class _DebitingPocketRepository extends FakePocketRepository {
  _DebitingPocketRepository(this.accountBalance);

  double accountBalance;
  final List<Pocket> pockets = [];

  @override
  Future<List<Pocket>> getPockets(String accountId) async => List.of(pockets);

  @override
  Future<Pocket> createPocket(
    String accountId,
    String name,
    double initialBalance,
  ) async {
    if (initialBalance > accountBalance) {
      throw const ValidationFailure('Saldo insuficiente en la cuenta');
    }
    accountBalance -= initialBalance;
    final pocket = Pocket(
      id: 'p-${pockets.length}',
      accountId: accountId,
      name: name,
      balance: initialBalance,
    );
    pockets.add(pocket);
    return pocket;
  }
}

Future<void> _pumpVault(
  WidgetTester tester,
  _DebitingPocketRepository repo,
) async {
  tester.view.physicalSize = const Size(800, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        transactionRepositoryProvider.overrideWithValue(
          FakeTransactionRepository(),
        ),
        pocketRepositoryProvider.overrideWithValue(repo),
        vaultDebtSummaryProvider(_accountId).overrideWith((ref) async => []),
        vaultItemsProvider(_accountId).overrideWith(
          (ref) async => const <VaultItem>[],
        ),
        accountsListProvider.overrideWith(
          (ref) async => [
            Account(
              id: _accountId,
              name: 'Trii',
              type: 'investment',
              balance: repo.accountBalance,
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
      child: const MaterialApp(
        locale: Locale('es', 'CO'),
        supportedLocales: [Locale('es', 'CO')],
        localizationsDelegates: [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: VaultScreen(
          accountId: _accountId,
          accountName: 'Trii',
          accountType: 'investment',
          accountBalance: 500000,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _createInvestment(
  WidgetTester tester,
  String name,
  String amount,
) async {
  await tester.tap(find.byTooltip('Nueva inversión'));
  await tester.pumpAndSettle();
  final fields = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(TextField),
  );
  await tester.enterText(fields.at(0), name);
  await tester.enterText(fields.at(1), amount);
  await tester.tap(find.widgetWithText(ElevatedButton, 'Crear'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('es_CO');
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'crear inversión con saldo inicial descuenta del disponible y el header '
    'se actualiza al instante',
    (tester) async {
      final repo = _DebitingPocketRepository(500000);
      await _pumpVault(tester, repo);
      expect(find.textContaining('500.000'), findsWidgets);

      await _createInvestment(tester, 'Acciones GEB', '200000');

      expect(find.byType(AlertDialog), findsNothing);
      expect(repo.accountBalance, 300000);
      expect(find.text('Acciones GEB'), findsOneWidget);
      // El header lee accountsListProvider: debe reflejar el nuevo disponible.
      expect(find.textContaining('300.000'), findsWidgets);
      expect(find.textContaining('500.000'), findsNothing);
    },
  );

  testWidgets(
    'crear inversión con saldo inicial mayor al disponible muestra el error '
    'y no cambia el saldo',
    (tester) async {
      final repo = _DebitingPocketRepository(500000);
      await _pumpVault(tester, repo);

      await _createInvestment(tester, 'Bitcoin', '900000');

      expect(find.text('Saldo insuficiente en la cuenta'), findsOneWidget);
      expect(repo.accountBalance, 500000);
      expect(repo.pockets, isEmpty);
      expect(find.textContaining('500.000'), findsWidgets);
      // El diálogo sigue abierto para corregir el monto.
      expect(find.byType(AlertDialog), findsOneWidget);
    },
  );
}
