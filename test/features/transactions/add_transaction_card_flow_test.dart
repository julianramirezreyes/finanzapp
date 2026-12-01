import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/budgets/data/budgets_provider.dart';
import 'package:finanzapp_v2/features/budgets/domain/budget.dart';
import 'package:finanzapp_v2/features/household/data/household_provider.dart';
import 'package:finanzapp_v2/features/household/domain/household.dart';
import 'package:finanzapp_v2/features/transactions/data/transaction_repository.dart';
import 'package:finanzapp_v2/features/transactions/data/transactions_provider.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:finanzapp_v2/features/transactions/presentation/add_transaction_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../support/fakes/fake_transaction_repository.dart';

Account _account(String id, String name, {String type = 'cash'}) =>
    Account(id: id, name: name, type: type, balance: 500000, currency: 'COP');

Map<String, dynamic> _card(String id, {String account = 'cc-acc'}) => {
  'id': id,
  'account_id': account,
  'title': 'Card $id',
  'total_debt': 95000.0,
  'month_debt': 20000.0,
};

Budget _goal(String id, String category) => Budget(
  id: id,
  userId: 'user-1',
  category: category,
  limitAmount: 100000,
  period: 'monthly',
);

final _household = Household(
  id: 'hh-1',
  userAId: 'user-1',
  userAEmail: 'a@example.test',
  status: 'active',
  createdAt: DateTime.utc(2026, 1, 1),
);

/// The cards the screen sees; tests mutate it to simulate a refresh.
final _cardsSource = StateProvider<List<Map<String, dynamic>>>(
  (ref) => [_card('card-1')],
);

class _Harness {
  _Harness(this.tester, this.repo, this.container);
  final WidgetTester tester;
  final FakeTransactionRepository repo;
  final ProviderContainer container;
}

Future<_Harness> _pump(
  WidgetTester tester, {
  List<Account>? accounts,
  List<Map<String, dynamic>> cards = const [],
  Transaction? edit,
  bool withHousehold = false,
  FakeTransactionRepository? repo,
  void Function()? onTxListFetch,
}) async {
  tester.view.physicalSize = const Size(800, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final fake = repo ?? FakeTransactionRepository();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        transactionRepositoryProvider.overrideWithValue(fake),
        accountsListProvider.overrideWith(
          (ref) async => accounts ?? [_account('cash-1', 'Efectivo')],
        ),
        householdProvider.overrideWith(
          (ref) async => withHousehold ? _household : null,
        ),
        budgetsListProvider(
          null,
        ).overrideWith((ref) async => [_goal('goal-p', 'Mercado')]),
        budgetsListProvider(
          'hh-1',
        ).overrideWith((ref) async => [_goal('goal-h', 'Servicios')]),
        _cardsSource.overrideWith((ref) => cards),
        creditCardsWithDebtProvider.overrideWith(
          (ref) async => ref.watch(_cardsSource),
        ),
        transactionsListProvider.overrideWith((ref) async {
          onTxListFetch?.call();
          return <Transaction>[];
        }),
      ],
      child: MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('es', 'ES'), Locale('en')],
        locale: const Locale('es', 'ES'),
        home: AddTransactionScreen(transactionToEdit: edit),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final container = ProviderScope.containerOf(
    tester.element(find.byType(AddTransactionScreen)),
  );
  return _Harness(tester, fake, container);
}

Finder _switchOf(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(Row)).first,
  matching: find.byType(Switch),
);

bool _enabled(WidgetTester tester, String label) =>
    tester.widget<Switch>(_switchOf(label)).onChanged != null;

Future<void> _enterAmount(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextFormField).first, text);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester, {String label = 'Guardar'}) async {
  final button = find.textContaining(label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> _toggle(WidgetTester tester, String label) async {
  await tester.tap(_switchOf(label));
  await tester.pumpAndSettle();
}

bool _contextEnabled(WidgetTester tester) {
  final dropdowns = tester.widgetList<DropdownButton<String>>(
    find.byType(DropdownButton<String>),
  );
  final context = dropdowns.firstWhere(
    (d) => d.items!.any((i) => i.value == 'household'),
  );
  return context.onChanged != null;
}

Transaction _tx({
  String type = 'expense',
  String category = 'GastoGeneral',
  String context = 'personal',
  String? householdId,
  String? budgetId,
  String? destination,
  String? pocketId,
  bool exclude = false,
  bool paidCc = false,
  String? vaultCardId,
  int installments = 1,
}) => Transaction(
  id: 'tx-1',
  accountId: 'cash-1',
  amount: 50000,
  type: type,
  category: category,
  description: 'Algo',
  date: DateTime.utc(2026, 11, 5, 12),
  context: context,
  householdId: householdId,
  budgetId: budgetId,
  destinationAccountId: destination,
  pocketId: pocketId,
  userId: 'user-1',
  excludeFromBalance: exclude,
  paidWithCreditCard: paidCc,
  vaultCardId: vaultCardId,
  installments: installments,
);

void main() {
  setUpAll(() async {
    await initializeDateFormatting('es_CO');
    await initializeDateFormatting('es');
  });

  group('pay card toggle (create)', () {
    testWidgets('records ONE payment through the use case, never a plain '
        'expense, with the default description', (tester) async {
      var txFetches = 0;
      final h = await _pump(
        tester,
        cards: [_card('card-1')],
        onTxListFetch: () => txFetches++,
      );
      h.container.listen(transactionsListProvider, (_, _) {});
      await tester.runAsync(
        () => h.container.read(transactionsListProvider.future),
      );
      final before = txFetches;

      await _toggle(tester, 'Pagar Tarjeta de Crédito');
      await _enterAmount(tester, '45000');
      await _save(tester);

      expect(h.repo.created, isEmpty);
      expect(h.repo.payments, hasLength(1));
      final p = h.repo.payments.single;
      expect(p.vaultCardId, 'card-1');
      expect(p.accountId, 'cash-1');
      expect(p.amount, 45000);
      expect(p.description, 'Pago Tarjeta de Crédito');
      expect(
        p.date.difference(DateTime.now()).inMinutes.abs(),
        lessThan(2),
        reason: 'the form keeps the picker date (default today)',
      );
      expect(
        txFetches,
        greaterThan(before),
        reason: 'one shared invalidation scope refreshes the movements too',
      );
    });

    testWidgets('keeps the user description and the picked date', (
      tester,
    ) async {
      final h = await _pump(tester, cards: [_card('card-1')]);
      await _toggle(tester, 'Pagar Tarjeta de Crédito');
      await _enterAmount(tester, '1000');
      await tester.enterText(find.byType(TextFormField).at(1), 'Abono mayo');
      await tester.tap(find.byIcon(Icons.calendar_today));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15').last);
      await tester.tap(find.text('ACEPTAR'));
      await tester.pumpAndSettle();
      await _save(tester);

      final p = h.repo.payments.single;
      expect(p.description, 'Abono mayo');
      expect(p.date.day, 15);
    });

    testWidgets('credit accounts are not offered as source and the default '
        'switches to a payable account', (tester) async {
      final h = await _pump(
        tester,
        accounts: [
          _account('cc-acc', 'TarjetaCredito', type: 'credit'),
          _account('cash-1', 'Efectivo'),
        ],
        cards: [_card('card-1')],
      );
      await _toggle(tester, 'Pagar Tarjeta de Crédito');

      await tester.tap(find.textContaining('Efectivo').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('TarjetaCredito'), findsNothing);
      await tester.tap(find.textContaining('Efectivo').last);
      await tester.pumpAndSettle();

      await _enterAmount(tester, '1000');
      await _save(tester);
      expect(h.repo.payments.single.accountId, 'cash-1');
    });

    testWidgets('hides the fields that would create inconsistent rows', (
      tester,
    ) async {
      await _pump(tester, cards: [_card('card-1')]);
      expect(find.text('No afectar saldo'), findsOneWidget);
      expect(find.text('Pagado con Tarjeta de Crédito'), findsOneWidget);

      await _toggle(tester, 'Pagar Tarjeta de Crédito');

      expect(find.text('No afectar saldo'), findsNothing);
      expect(find.text('Pagado con Tarjeta de Crédito'), findsNothing);
      expect(find.text('Esta selección no consume una meta.'), findsOneWidget);
      expect(_contextEnabled(tester), isFalse, reason: 'payments are personal');
    });

    testWidgets('without cards the toggle is disabled and explains why', (
      tester,
    ) async {
      final h = await _pump(tester, cards: const []);
      expect(_enabled(tester, 'Pagar Tarjeta de Crédito'), isFalse);
      expect(
        find.text('No hay tarjetas de crédito registradas en la bóveda'),
        findsWidgets,
      );
      expect(h.repo.payments, isEmpty);
    });

    testWidgets('without a payable account the toggle is disabled', (
      tester,
    ) async {
      await _pump(
        tester,
        accounts: [_account('cc-acc', 'Solo crédito', type: 'credit')],
        cards: [_card('card-1')],
      );
      expect(_enabled(tester, 'Pagar Tarjeta de Crédito'), isFalse);
      expect(
        find.text('No hay cuentas disponibles para realizar el pago'),
        findsOneWidget,
      );
    });

    testWidgets('a vanished card blocks the save: NO silent plain expense', (
      tester,
    ) async {
      final h = await _pump(tester, cards: [_card('card-1')]);
      await _toggle(tester, 'Pagar Tarjeta de Crédito');
      await _enterAmount(tester, '45000');

      h.container.read(_cardsSource.notifier).state = [_card('card-2')];
      await tester.pumpAndSettle();
      // The selection is now stale (card-1 is gone).
      await _save(tester);

      expect(h.repo.payments, isEmpty);
      expect(h.repo.created, isEmpty, reason: 'never falls back to an expense');
      expect(
        find.text('Selecciona la tarjeta que vas a pagar'),
        findsOneWidget,
      );
    });

    testWidgets('amount over the maximum is blocked', (tester) async {
      final h = await _pump(tester, cards: [_card('card-1')]);
      await _toggle(tester, 'Pagar Tarjeta de Crédito');
      await _enterAmount(tester, '10000001');
      await _save(tester);

      expect(h.repo.payments, isEmpty);
      expect(h.repo.created, isEmpty);
      expect(
        find.text('El monto excede el máximo permitido para un pago'),
        findsOneWidget,
      );
    });

    testWidgets('server failure keeps the form open and creates nothing', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        cards: [_card('card-1')],
        repo: FakeTransactionRepository(error: StateError('boom')),
      );
      await _toggle(tester, 'Pagar Tarjeta de Crédito');
      await _enterAmount(tester, '1000');
      await _save(tester);

      expect(h.repo.payments, isEmpty);
      expect(h.repo.created, isEmpty);
      expect(find.byType(AddTransactionScreen), findsOneWidget);
    });

    testWidgets('switching the type away from expense turns the payment off', (
      tester,
    ) async {
      final h = await _pump(tester, cards: [_card('card-1')]);
      await _toggle(tester, 'Pagar Tarjeta de Crédito');
      await tester.tap(find.text('Ingreso'));
      await tester.pumpAndSettle();
      await _enterAmount(tester, '2000');
      await _save(tester);

      expect(h.repo.payments, isEmpty);
      expect(h.repo.created.single['type'], 'income');
    });
  });

  group('context stays enabled with the card toggle (item 5)', () {
    testWidgets('enabled, keeps the toggle and the card, household purchase', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        cards: [_card('card-1')],
        withHousehold: true,
      );
      await _toggle(tester, 'Pagado con Tarjeta de Crédito');
      expect(_contextEnabled(tester), isTrue);

      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hogar').last);
      await tester.pumpAndSettle();

      expect(
        tester.widget<Switch>(_switchOf('Pagado con Tarjeta de Crédito')).value,
        isTrue,
        reason: 'changing the context must not undo the card purchase',
      );
      expect(find.textContaining('Card card-1'), findsWidgets);
      // The goal list is per context: the selection resets to General.
      expect(find.text('Gasto General'), findsOneWidget);

      await _enterAmount(tester, '30000');
      await _save(tester);

      final c = h.repo.created.single;
      expect(c['context'], 'household');
      expect(c['householdId'], 'hh-1');
      expect(c['paidWithCreditCard'], isTrue);
      expect(c['vaultCardId'], 'card-1');
      expect(c['excludeFromBalance'], isTrue);
    });

    testWidgets('household context offers the household goals', (tester) async {
      await _pump(tester, cards: [_card('card-1')], withHousehold: true);
      await _toggle(tester, 'Pagado con Tarjeta de Crédito');
      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hogar').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Gasto General'));
      await tester.pumpAndSettle();
      expect(find.text('Servicios'), findsWidgets);
      expect(find.text('Mercado'), findsNothing);
    });
  });

  group('edit honesty', () {
    testWidgets('canonical payment: payment fixed, type locked, update keeps '
        'identity', (tester) async {
      final h = await _pump(
        tester,
        cards: [_card('card-1')],
        edit: _tx(category: 'Pago Tarjeta', vaultCardId: 'card-1'),
      );
      expect(
        tester.widget<Switch>(_switchOf('Pagar Tarjeta de Crédito')).value,
        isTrue,
      );
      expect(_enabled(tester, 'Pagar Tarjeta de Crédito'), isFalse);
      expect(
        tester
            .widget<SegmentedButton<String>>(
              find.byType(SegmentedButton<String>),
            )
            .onSelectionChanged,
        isNull,
      );
      expect(find.text('No afectar saldo'), findsNothing);

      await _enterAmount(tester, '60000');
      await _save(tester, label: 'Actualizar');

      expect(h.repo.created, isEmpty);
      expect(h.repo.payments, isEmpty);
      final u = h.repo.updated.single;
      expect(u.amount, 60000);
      expect(u.category, 'Pago Tarjeta');
      expect(u.vaultCardId, 'card-1');
      expect(u.budgetId, isNull);
      expect(u.paidWithCreditCard, isFalse);
      expect(u.type, 'expense');
    });

    testWidgets('a non-canonical Pago Tarjeta row keeps its category', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        cards: [_card('card-1')],
        edit: _tx(category: 'Pago Tarjeta'),
      );
      expect(find.text('Pago Tarjeta'), findsOneWidget);
      await _save(tester, label: 'Actualizar');
      expect(h.repo.updated.single.category, 'Pago Tarjeta');
    });

    testWidgets('settings SQL ignores are locked and the payload keeps the '
        'stored values (pocket, context, flags)', (tester) async {
      final h = await _pump(
        tester,
        cards: [_card('card-1')],
        withHousehold: true,
        edit: _tx(
          context: 'household',
          householdId: 'hh-1',
          exclude: true,
          pocketId: 'pocket-1',
        ),
      );
      expect(_enabled(tester, 'Pagar Tarjeta de Crédito'), isFalse);
      expect(_enabled(tester, 'No afectar saldo'), isFalse);
      expect(_enabled(tester, 'Pagado con Tarjeta de Crédito'), isFalse);
      expect(_contextEnabled(tester), isFalse);
      expect(find.text('No se puede cambiar al editar'), findsWidgets);

      await _save(tester, label: 'Actualizar');
      final u = h.repo.updated.single;
      expect(u.context, 'household');
      expect(u.householdId, 'hh-1');
      expect(u.excludeFromBalance, isTrue);
      expect(u.pocketId, 'pocket-1');
      expect(u.paidWithCreditCard, isFalse);
    });

    testWidgets('a card purchase keeps its card and installments editable', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        cards: [_card('card-1')],
        edit: _tx(
          paidCc: true,
          exclude: true,
          vaultCardId: 'card-1',
          installments: 3,
        ),
      );
      expect(_enabled(tester, 'Pagado con Tarjeta de Crédito'), isFalse);
      await _save(tester, label: 'Actualizar');
      final u = h.repo.updated.single;
      expect(u.paidWithCreditCard, isTrue);
      expect(u.vaultCardId, 'card-1');
      expect(u.installments, 3);
      expect(u.excludeFromBalance, isTrue);
    });
  });

  // Kind matrix, form payload level. The SQL half (balance and card debt for
  // create/update/delete of each kind) lives in
  // supabase/tests/33_transaction_kind_matrix.test.sql.
  group('kind matrix: create payload', () {
    final two = [_account('cash-1', 'Efectivo'), _account('bank-2', 'Banco')];

    testWidgets('normal expense', (tester) async {
      final h = await _pump(tester);
      await _enterAmount(tester, '1000');
      await _save(tester);
      final c = h.repo.created.single;
      expect(c['type'], 'expense');
      expect(c['context'], 'personal');
      expect(c['excludeFromBalance'], isFalse);
      expect(c['paidWithCreditCard'], isFalse);
      expect(c['vaultCardId'], isNull);
    });

    testWidgets('income', (tester) async {
      final h = await _pump(tester);
      await tester.tap(find.text('Ingreso'));
      await tester.pumpAndSettle();
      await _enterAmount(tester, '1000');
      await _save(tester);
      final c = h.repo.created.single;
      expect(c['type'], 'income');
      expect(c['paidWithCreditCard'], isFalse);
      expect(c['vaultCardId'], isNull);
    });

    testWidgets('transfer', (tester) async {
      final h = await _pump(tester, accounts: two);
      await tester.tap(find.text('Transferencia'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButton<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Banco').last);
      await tester.pumpAndSettle();
      await _enterAmount(tester, '1000');
      await _save(tester);
      final c = h.repo.created.single;
      expect(c['type'], 'transfer');
      expect(c['destinationAccountId'], 'bank-2');
      expect(c['vaultCardId'], isNull);
    });

    testWidgets('expense paid with a credit card', (tester) async {
      final h = await _pump(tester, cards: [_card('card-1')]);
      await _toggle(tester, 'Pagado con Tarjeta de Crédito');
      await _enterAmount(tester, '1000');
      await _save(tester);
      final c = h.repo.created.single;
      expect(c['paidWithCreditCard'], isTrue);
      expect(c['vaultCardId'], 'card-1');
      expect(c['excludeFromBalance'], isTrue);
      expect(h.repo.payments, isEmpty);
    });

    testWidgets('credit card payment through the form toggle', (tester) async {
      final h = await _pump(tester, cards: [_card('card-1')]);
      await _toggle(tester, 'Pagar Tarjeta de Crédito');
      await _enterAmount(tester, '1000');
      await _save(tester);
      expect(h.repo.created, isEmpty);
      expect(h.repo.payments.single.vaultCardId, 'card-1');
    });

    testWidgets('"No afectar saldo"', (tester) async {
      final h = await _pump(tester);
      await _toggle(tester, 'No afectar saldo');
      await _enterAmount(tester, '1000');
      await _save(tester);
      expect(h.repo.created.single['excludeFromBalance'], isTrue);
    });

    testWidgets('household expense', (tester) async {
      final h = await _pump(tester, withHousehold: true);
      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hogar').last);
      await tester.pumpAndSettle();
      await _enterAmount(tester, '1000');
      await _save(tester);
      final c = h.repo.created.single;
      expect(c['context'], 'household');
      expect(c['householdId'], 'hh-1');
    });
  });

  group('kind matrix: update payload (stored flags are preserved)', () {
    final kinds = <String, Transaction>{
      'normal expense': _tx(),
      'income': _tx(type: 'income', category: 'Salario'),
      'transfer': _tx(
        type: 'transfer',
        category: 'Transferencia',
        destination: 'bank-2',
      ),
      'card purchase': _tx(
        paidCc: true,
        exclude: true,
        vaultCardId: 'card-1',
        installments: 2,
      ),
      'card payment': _tx(category: 'Pago Tarjeta', vaultCardId: 'card-1'),
      'no afectar saldo': _tx(exclude: true),
      'household expense': _tx(context: 'household', householdId: 'hh-1'),
    };

    kinds.forEach((name, tx) {
      testWidgets(name, (tester) async {
        final h = await _pump(
          tester,
          accounts: [_account('cash-1', 'Efectivo'), _account('bank-2', 'B')],
          cards: [_card('card-1')],
          withHousehold: true,
          edit: tx,
        );
        await _enterAmount(tester, '70000');
        await _save(tester, label: 'Actualizar');

        final u = h.repo.updated.single;
        expect(h.repo.created, isEmpty);
        expect(u.amount, 70000);
        expect(u.type, tx.type);
        expect(u.context, tx.context);
        expect(u.householdId, tx.householdId);
        expect(u.excludeFromBalance, tx.excludeFromBalance);
        expect(u.paidWithCreditCard, tx.paidWithCreditCard);
        expect(u.vaultCardId, tx.vaultCardId);
        expect(u.destinationAccountId, tx.destinationAccountId);
      });
    });
  });
}
