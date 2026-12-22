import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'package:finanzapp_v2/features/accounts/data/accounts_provider.dart';
import 'package:finanzapp_v2/features/accounts/data/pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/data/vault_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/account.dart';
import 'package:finanzapp_v2/features/accounts/domain/vault_item.dart';
import 'package:finanzapp_v2/features/accounts/presentation/vault_screen.dart';
import 'package:finanzapp_v2/features/auth/presentation/auth_controller.dart';
import 'package:finanzapp_v2/features/bank_movements/data/bank_movements_provider.dart';
import 'package:finanzapp_v2/features/bank_movements/domain/bank_movement.dart';
import 'package:finanzapp_v2/features/bank_movements/presentation/bank_movements_screen.dart';
import 'package:finanzapp_v2/features/budgets/presentation/financial_planning_screen.dart';
import 'package:finanzapp_v2/features/budgets/presentation/widgets/budget_card.dart';
import 'package:finanzapp_v2/features/household/data/household_provider.dart';
import 'package:finanzapp_v2/features/transactions/domain/transaction.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/budgets_tab_harness.dart';

/// Android 3-button navigation bar height in logical pixels.
const double _navBar = 48;
const Size _screen = Size(800, 900);

/// Simulates an Android phone with the 3-button navigation bar: the window is
/// edge-to-edge, so the bottom padding/viewPadding carry the bar height.
void _simulateThreeButtonNavBar(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = _screen;
  tester.view.padding = const FakeViewPadding(bottom: _navBar);
  tester.view.viewPadding = const FakeViewPadding(bottom: _navBar);
  addTearDown(tester.view.reset);
}

Widget _localizedApp(Widget home) => MaterialApp(
  locale: const Locale('es', 'CO'),
  supportedLocales: const [Locale('es', 'CO')],
  localizationsDelegates: const [
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: home,
);

Future<void> _scrollToEnd(WidgetTester tester, Finder scrollable) async {
  for (var i = 0; i < 5; i++) {
    await tester.drag(scrollable, const Offset(0, -3000));
    await tester.pumpAndSettle();
  }
}

double _screenBottom(WidgetTester tester) =>
    tester.view.physicalSize.height / tester.view.devicePixelRatio;

void main() {
  setUpAll(() => initializeDateFormatting('es_CO', null));
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('scrollPaddingWithBottomInset', () {
    testWidgets('adds the bottom system inset (and FAB clearance)', (
      tester,
    ) async {
      _simulateThreeButtonNavBar(tester);
      late EdgeInsets plain;
      late EdgeInsets withFab;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              plain = scrollPaddingWithBottomInset(
                context,
                const EdgeInsets.all(16),
              );
              withFab = scrollPaddingWithBottomInset(
                context,
                const EdgeInsets.all(16),
                fab: true,
              );
              return const SizedBox();
            },
          ),
        ),
      );
      expect(plain, const EdgeInsets.fromLTRB(16, 16, 16, 16 + _navBar));
      expect(
        withFab,
        const EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 + _navBar + kFabScrollClearance,
        ),
      );
    });

    testWidgets('keeps the original padding when there is no inset', (
      tester,
    ) async {
      late EdgeInsets plain;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              plain = scrollPaddingWithBottomInset(
                context,
                const EdgeInsets.all(16),
              );
              return const SizedBox();
            },
          ),
        ),
      );
      expect(plain, const EdgeInsets.all(16));
    });
  });

  testWidgets(
    'Planificación Financiera: last budget card (progress bar) clears the '
    '3-button nav bar when scrolled to the end',
    (tester) async {
      _simulateThreeButtonNavBar(tester);
      final budgets = [
        for (var i = 0; i < 8; i++)
          fakeBudgetMeta(
            id: 'e$i',
            type: i.isEven ? 'expense' : 'investment',
            monthlyQuota: 50000,
            currentAmount: 10000,
          ),
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            userProvider.overrideWithValue(fakeUser()),
            householdProvider.overrideWith((ref) async => null),
            personalIncomesOverride(seedAmount: 1000000),
            ...personalBudgetOverrides(
              config: fakePersonalConfig(),
              budgets: budgets,
            ),
          ],
          child: _localizedApp(const FinancialPlanningScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal'));
      await tester.pumpAndSettle();

      await _scrollToEnd(
        tester,
        find.byType(SingleChildScrollView).hitTestable().first,
      );

      final cards = find.byType(BudgetCard);
      expect(cards, findsWidgets);
      // Bottom-most card on screen.
      var lastBottom = 0.0;
      for (final e in cards.evaluate()) {
        final box = e.renderObject! as RenderBox;
        final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
        if (bottom > lastBottom) lastBottom = bottom;
      }
      expect(
        lastBottom,
        lessThanOrEqualTo(_screenBottom(tester) - _navBar),
        reason: 'la última tarjeta debe quedar por encima de la barra',
      );
      // Its progress bar too.
      final bars = find.byType(LinearProgressIndicator);
      for (final e in bars.evaluate()) {
        final box = e.renderObject! as RenderBox;
        final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
        expect(bottom, lessThanOrEqualTo(_screenBottom(tester) - _navBar));
      }
    },
  );

  testWidgets('Bóveda: last content and FAB clear the 3-button nav bar', (
    tester,
  ) async {
    _simulateThreeButtonNavBar(tester);
    const accountId = 'acc-1';
    const ctx = BankContext(bankId: accountId, accountNames: {});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pocketsProvider(accountId).overrideWith((ref) async => []),
          vaultDebtSummaryProvider(accountId).overrideWith((ref) async => []),
          vaultItemsProvider(
            accountId,
          ).overrideWith((ref) async => <VaultItem>[]),
          accountsListProvider.overrideWith(
            (ref) async => [
              Account(
                id: accountId,
                name: 'Pibank',
                type: 'savings',
                balance: 1000,
                currency: 'COP',
              ),
            ],
          ),
          bankMovementsProvider.overrideWith(
            (ref, id) async => BankMovementsData(
              movements: buildBankMovements([
                for (var i = 0; i < 5; i++)
                  Transaction(
                    id: 't$i',
                    accountId: accountId,
                    amount: 1000,
                    type: 'expense',
                    category: 'General',
                    description: 'Mov $i',
                    date: DateTime.now().toUtc().subtract(
                      Duration(days: i, minutes: 1),
                    ),
                    context: 'personal',
                    userId: '',
                  ),
              ], ctx),
              context: ctx,
              cards: const [],
            ),
          ),
        ],
        child: _localizedApp(
          const VaultScreen(
            accountId: accountId,
            accountName: 'Pibank',
            accountType: 'savings',
            accountBalance: 1000,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scrollable = find.byType(SingleChildScrollView).first;
    await _scrollToEnd(tester, scrollable);

    final safeBottom = _screenBottom(tester) - _navBar;
    final content = tester.widget<SingleChildScrollView>(scrollable);
    final column = find
        .descendant(of: scrollable, matching: find.byType(Column))
        .first;
    final colBox = tester.renderObject<RenderBox>(column);
    final contentBottom = colBox
        .localToGlobal(Offset(0, colBox.size.height))
        .dy;
    expect(content.padding, isNotNull);
    expect(contentBottom, lessThanOrEqualTo(safeBottom));

    final fab = tester.getRect(find.byType(FloatingActionButton));
    expect(fab.bottom, lessThanOrEqualTo(safeBottom));
    // Last content is not hidden behind the FAB either.
    expect(contentBottom, lessThanOrEqualTo(fab.top));
  });

  testWidgets(
    'Historial de movimientos del banco: footer clears the 3-button nav bar',
    (tester) async {
      _simulateThreeButtonNavBar(tester);
      const bank = 'nequi';
      const ctx = BankContext(bankId: bank, accountNames: {bank: 'Nequi'});
      final data = BankMovementsData(
        movements: buildBankMovements([
          for (var i = 0; i < 25; i++)
            Transaction(
              id: 'm$i',
              accountId: bank,
              amount: 1000,
              type: 'expense',
              category: 'General',
              description: 'Mov $i',
              date: DateTime.now().toUtc().subtract(
                Duration(days: i, minutes: 1),
              ),
              context: 'personal',
              userId: '',
            ),
        ], ctx),
        context: ctx,
        cards: const [],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bankMovementsProvider.overrideWith((ref, id) async => data),
          ],
          child: _localizedApp(
            const BankMovementsScreen(accountId: bank, accountName: 'Nequi'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await _scrollToEnd(tester, find.byType(CustomScrollView));

      final footer = find.textContaining('Fin del historial');
      expect(footer, findsOneWidget);
      expect(
        tester.getRect(footer).bottom,
        lessThanOrEqualTo(_screenBottom(tester) - _navBar),
      );
    },
  );
}
