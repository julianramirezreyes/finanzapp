import 'package:finanzapp_v2/features/bank_movements/data/bank_movements_provider.dart';
import 'package:finanzapp_v2/features/bank_movements/domain/bank_movement.dart';
import 'package:finanzapp_v2/features/bank_movements/presentation/bank_movements_screen.dart';
import 'package:finanzapp_v2/features/bank_movements/presentation/widgets/bank_movements_preview_section.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

const _bank = 'nequi';

const _ctx = BankContext(
  bankId: _bank,
  accountNames: {_bank: 'Nequi', 'bcol': 'Bancolombia'},
);

Transaction _tx(
  String id,
  String description, {
  String type = 'expense',
  double amount = 1000,
  String account = _bank,
  String? destination,
  int daysAgo = 0,
}) {
  return Transaction(
    id: id,
    accountId: account,
    amount: amount,
    type: type,
    category: 'General',
    description: description,
    date: DateTime.now().toUtc().subtract(Duration(days: daysAgo, minutes: 1)),
    context: 'personal',
    destinationAccountId: destination,
    userId: '',
  );
}

BankMovementsData _data(List<Transaction> txs) => BankMovementsData(
  movements: buildBankMovements(txs, _ctx),
  context: _ctx,
  cards: const [],
);

Widget _app(Widget child, Future<BankMovementsData> Function() load) {
  return ProviderScope(
    overrides: [bankMovementsProvider.overrideWith((ref, id) => load())],
    child: MaterialApp(
      locale: const Locale('es', 'CO'),
      supportedLocales: const [Locale('es', 'CO')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    ),
  );
}

void main() {
  setUpAll(() => initializeDateFormatting('es_CO', null));

  testWidgets('history lists movements, totals and filters by search', (
    tester,
  ) async {
    final data = _data([
      _tx('1', 'Salario', type: 'income', amount: 5000),
      _tx('2', 'Mercado', amount: 2000),
      _tx(
        '3',
        'Desde Bancolombia',
        type: 'transfer',
        account: 'bcol',
        destination: _bank,
        amount: 700,
      ),
    ]);
    await tester.pumpWidget(
      _app(
        const BankMovementsScreen(accountId: _bank, accountName: 'Nequi'),
        () async => data,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Salario'), findsOneWidget);
    expect(find.text('Mercado'), findsOneWidget);
    expect(find.text('Desde Bancolombia'), findsOneWidget);
    expect(find.textContaining('3 movimientos'), findsOneWidget);
    // Ingresos = 5000 + 700 received transfer; Egresos = 2000.
    expect(find.textContaining('5.700'), findsWidgets);
    expect(find.textContaining('2.000'), findsWidgets);

    await tester.enterText(find.byType(TextField), 'mercado');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.text('Mercado'), findsOneWidget);
    expect(find.text('Salario'), findsNothing);
    expect(find.textContaining('1 movimientos'), findsWidgets);
  });

  testWidgets('history shows empty state without movements', (tester) async {
    await tester.pumpWidget(
      _app(
        const BankMovementsScreen(accountId: _bank, accountName: 'Nequi'),
        () async => _data([]),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sin movimientos'), findsOneWidget);
  });

  testWidgets('history shows error state with retry', (tester) async {
    await tester.pumpWidget(
      _app(
        const BankMovementsScreen(accountId: _bank, accountName: 'Nequi'),
        () async => throw Exception('boom'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No se pudieron cargar los movimientos'), findsOneWidget);
    expect(find.text('Reintentar'), findsOneWidget);
  });

  testWidgets('history loads more as the user scrolls', (tester) async {
    final data = _data([
      for (var i = 0; i < 30; i++) _tx('m$i', 'Mov $i', daysAgo: i),
    ]);
    await tester.pumpWidget(
      _app(
        const BankMovementsScreen(
          accountId: _bank,
          accountName: 'Nequi',
          pageSize: 10,
        ),
        () async => data,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Mov 29'), findsNothing);

    for (var i = 0; i < 6; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.text('Mov 29'), findsOneWidget);
    expect(find.textContaining('Fin del historial'), findsOneWidget);
  });

  testWidgets('preview shows the latest movements and Ver todo', (
    tester,
  ) async {
    final data = _data([
      for (var i = 0; i < 7; i++) _tx('p$i', 'Prev $i', daysAgo: i),
    ]);
    await tester.pumpWidget(
      _app(
        const Scaffold(
          body: SingleChildScrollView(
            child: BankMovementsPreviewSection(
              accountId: _bank,
              accountName: 'Nequi',
            ),
          ),
        ),
        () async => data,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Movimientos'), findsOneWidget);
    expect(find.text('Ver todo'), findsOneWidget);
    expect(find.text('Prev 0'), findsOneWidget);
    expect(find.text('Prev 4'), findsOneWidget);
    expect(find.text('Prev 5'), findsNothing);
    expect(find.text('Ver los 7 movimientos'), findsOneWidget);
  });
}
