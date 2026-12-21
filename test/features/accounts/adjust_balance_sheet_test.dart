import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/accounts/presentation/adjust_balance_sheet.dart';
import 'package:finanzapp_v2/features/accounts/presentation/vault_screen.dart';
import 'package:finanzapp_v2/features/bank_movements/data/bank_movements_provider.dart';
import 'package:finanzapp_v2/features/bank_movements/domain/bank_movement.dart';
import 'package:finanzapp_v2/features/transactions/data/transaction_repository.dart';
import 'package:finanzapp_v2/shared/ui/widgets/branded_vault_header.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fakes/fake_transaction_repository.dart';

const _accountId = 'pibank';

/// Saldo "en la base de datos" simulado: el fake lo actualiza al crear el
/// movimiento, igual que el trigger de saldo.
late double _dbBalance;

Account _account() => Account(
  id: _accountId,
  name: 'Pibank',
  type: 'investment',
  balance: _dbBalance,
  currency: 'COP',
);

class _ApplyingTransactionRepository extends FakeTransactionRepository {
  _ApplyingTransactionRepository();

  @override
  Future<void> createTransaction({
    required String accountId,
    required double amount,
    required String type,
    required String category,
    required String description,
    required DateTime date,
    required String context,
    String? householdId,
    String? budgetId,
    String? destinationAccountId,
    String? pocketId,
    bool excludeFromBalance = false,
    bool paidWithCreditCard = false,
    String? creditCardAccountId,
    String? vaultCardId,
    int installments = 1,
  }) async {
    await super.createTransaction(
      accountId: accountId,
      amount: amount,
      type: type,
      category: category,
      description: description,
      date: date,
      context: context,
      householdId: householdId,
      budgetId: budgetId,
      destinationAccountId: destinationAccountId,
      pocketId: pocketId,
      excludeFromBalance: excludeFromBalance,
      paidWithCreditCard: paidWithCreditCard,
      creditCardAccountId: creditCardAccountId,
      vaultCardId: vaultCardId,
      installments: installments,
    );
    _dbBalance += type == 'income' ? amount : -amount;
  }
}

const _localizations = <LocalizationsDelegate<dynamic>>[
  GlobalMaterialLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
];

List<Override> _overrides(FakeTransactionRepository repo) => [
  transactionRepositoryProvider.overrideWithValue(repo),
  pocketsProvider(_accountId).overrideWith((ref) async => []),
  vaultDebtSummaryProvider(_accountId).overrideWith((ref) async => []),
  vaultItemsProvider(_accountId).overrideWith((ref) async => <VaultItem>[]),
  accountsListProvider.overrideWith((ref) async {
    return [_account()];
  }),
  bankMovementsProvider(_accountId).overrideWith(
    (ref) async => const BankMovementsData(
      movements: [],
      context: BankContext(bankId: _accountId),
      cards: [],
    ),
  ),
];

Future<void> _pumpVault(
  WidgetTester tester,
  FakeTransactionRepository repo, {
  double? passedBalance,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: _overrides(repo),
      child: MaterialApp(
        locale: const Locale('es', 'CO'),
        supportedLocales: const [Locale('es', 'CO')],
        localizationsDelegates: _localizations,
        home: VaultScreen(
          accountId: _accountId,
          accountName: 'Pibank',
          accountType: 'investment',
          // Como al navegar desde la lista de cuentas: saldo "foto".
          accountBalance: passedBalance,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

FilledButton _confirm(WidgetTester tester) => tester.widget<FilledButton>(
  find.byKey(const Key('adjust-balance-confirm')),
);

void main() {
  setUpAll(() async {
    await initializeDateFormatting('es_CO');
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _dbBalance = -935438;
  });

  testWidgets('el botón "Ajustar saldo" está en el header aunque la bóveda '
      'esté vacía', (tester) async {
    await _pumpVault(
      tester,
      FakeTransactionRepository(),
      passedBalance: -935438,
    );
    expect(find.text('Bóveda vacía'), findsOneWidget);
    expect(find.byKey(const Key('adjust-balance-button')), findsOneWidget);
    expect(find.text('Ajustar saldo'), findsOneWidget);
  });

  testWidgets('Pibank -935.438 -> 0 registra un ingreso de 935.438 y el header '
      'se actualiza aunque se abrió con el saldo viejo', (tester) async {
    final repo = _ApplyingTransactionRepository();
    await _pumpVault(tester, repo, passedBalance: -935438);

    var header = tester.widget<BrandedVaultHeader>(
      find.byType(BrandedVaultHeader),
    );
    expect(header.total, contains('935.438'));

    await tester.tap(find.byKey(const Key('adjust-balance-button')));
    await tester.pumpAndSettle();

    expect(find.byType(AdjustBalanceSheet), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('adjust-balance-current'))).data,
      contains('935.438'),
    );
    // Sin saldo escrito: no se puede confirmar.
    expect(_confirm(tester).onPressed, isNull);

    await tester.enterText(find.byKey(const Key('adjust-balance-target')), '0');
    await tester.pump();
    expect(
      find.textContaining('Se registrará un ingreso de +'),
      findsOneWidget,
    );
    expect(_confirm(tester).onPressed, isNotNull);

    await tester.enterText(
      find.byKey(const Key('adjust-balance-note')),
      'Rendimientos Pibank',
    );
    await tester.tap(find.byKey(const Key('adjust-balance-confirm')));
    await tester.pumpAndSettle();

    expect(repo.created, hasLength(1));
    final created = repo.created.single;
    expect(created['accountId'], _accountId);
    expect(created['type'], 'income');
    expect(created['amount'], 935438);
    expect(created['category'], 'Ajuste de saldo');
    expect(created['description'], 'Ajuste de saldo · Rendimientos Pibank');
    expect(created['context'], 'personal');

    expect(find.byType(AdjustBalanceSheet), findsNothing);
    expect(_dbBalance, 0);
    header = tester.widget<BrandedVaultHeader>(find.byType(BrandedVaultHeader));
    expect(header.total, isNot(contains('935.438')));
    expect(header.total, contains('0'));
    expect(find.textContaining('Saldo ajustado a'), findsOneWidget);
  });

  testWidgets('saldo positivo -> menor registra un gasto por la diferencia', (
    tester,
  ) async {
    _dbBalance = 500000;
    final repo = _ApplyingTransactionRepository();
    await _pumpVault(tester, repo, passedBalance: 500000);

    await tester.tap(find.byKey(const Key('adjust-balance-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('adjust-balance-target')),
      '120000',
    );
    await tester.pump();
    expect(find.textContaining('Se registrará un gasto de -'), findsOneWidget);

    await tester.tap(find.byKey(const Key('adjust-balance-confirm')));
    await tester.pumpAndSettle();

    expect(repo.created, hasLength(1));
    expect(repo.created.single['type'], 'expense');
    expect(repo.created.single['amount'], 380000);
    expect(repo.created.single['description'], 'Ajuste de saldo');
    expect(_dbBalance, 120000);
  });

  testWidgets('si el saldo ya coincide no se crea ningún movimiento', (
    tester,
  ) async {
    final repo = _ApplyingTransactionRepository();
    await _pumpVault(tester, repo, passedBalance: -935438);

    await tester.tap(find.byKey(const Key('adjust-balance-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('adjust-balance-target')),
      '-935438',
    );
    await tester.pump();

    expect(find.text('El saldo ya coincide'), findsOneWidget);
    expect(_confirm(tester).onPressed, isNull);
    expect(repo.created, isEmpty);
  });

  testWidgets('admite escribir un saldo real negativo con el botón de signo', (
    tester,
  ) async {
    _dbBalance = 0;
    final repo = _ApplyingTransactionRepository();
    await _pumpVault(tester, repo, passedBalance: 0);

    await tester.tap(find.byKey(const Key('adjust-balance-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('adjust-balance-target')),
      '50000',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('adjust-balance-toggle-sign')));
    await tester.pump();

    expect(
      tester
          .widget<TextField>(find.byKey(const Key('adjust-balance-target')))
          .controller!
          .text,
      '-50.000',
    );
    expect(find.textContaining('Se registrará un gasto de -'), findsOneWidget);

    await tester.tap(find.byKey(const Key('adjust-balance-confirm')));
    await tester.pumpAndSettle();
    expect(repo.created.single['type'], 'expense');
    expect(repo.created.single['amount'], 50000);
    expect(_dbBalance, -50000);
  });

  testWidgets('un error del servidor se muestra y la hoja sigue abierta', (
    tester,
  ) async {
    final repo = FakeTransactionRepository(
      error: const ValidationFailure('El monto debe ser mayor a cero'),
    );
    await _pumpVault(tester, repo, passedBalance: -935438);

    await tester.tap(find.byKey(const Key('adjust-balance-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('adjust-balance-target')), '0');
    await tester.pump();
    await tester.tap(find.byKey(const Key('adjust-balance-confirm')));
    await tester.pumpAndSettle();

    expect(find.byType(AdjustBalanceSheet), findsOneWidget);
    expect(find.text('El monto debe ser mayor a cero'), findsOneWidget);
    expect(_confirm(tester).onPressed, isNotNull);
  });

  testWidgets('cancelar no crea movimientos', (tester) async {
    final repo = _ApplyingTransactionRepository();
    await _pumpVault(tester, repo, passedBalance: -935438);
    await tester.tap(find.byKey(const Key('adjust-balance-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('adjust-balance-target')), '0');
    await tester.pump();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(repo.created, isEmpty);
    expect(find.byType(AdjustBalanceSheet), findsNothing);
  });
}
