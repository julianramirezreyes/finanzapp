import 'dart:convert';

import 'package:finanzapp_v2/core/theme/app_theme.dart';
import 'package:finanzapp_v2/features/investment_tools/data/dividend_comparator_storage.dart';
import 'package:finanzapp_v2/features/investment_tools/presentation/dividend_comparator_screen.dart';
import 'package:finanzapp_v2/features/investment_tools/presentation/investment_tools_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app({String initial = InvestmentToolsRoutes.dividendComparator}) {
  final router = GoRouter(
    initialLocation: initial,
    routes: [
      GoRoute(
        path: InvestmentToolsRoutes.hub,
        builder: (_, _) => const InvestmentToolsScreen(),
        routes: [
          GoRoute(
            path: 'dividends',
            builder: (_, _) => const DividendComparatorScreen(),
          ),
        ],
      ),
    ],
  );
  return ProviderScope(
    child: MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
  );
}

String _norm(String s) => s.replaceAll('\u00a0', ' ');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('el hub lista el Comparador de dividendos y navega a él', (
    tester,
  ) async {
    await tester.pumpWidget(_app(initial: InvestmentToolsRoutes.hub));
    await tester.pumpAndSettle();

    expect(find.text('Herramientas de inversión'), findsOneWidget);
    expect(find.text('Comparador de dividendos'), findsOneWidget);

    await tester.tap(find.text('Comparador de dividendos'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('dividend-amount-field')), findsOneWidget);
    expect(find.text('Agrega empresas para comparar'), findsOneWidget);
  });

  testWidgets('el ejemplo muestra GEB como mejor opción y se guarda', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 5000);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('dividend-load-example')));
    await tester.tap(find.byKey(const Key('dividend-load-example')));
    await tester.pumpAndSettle();

    final summary = find.byKey(const Key('dividend-best-summary'));
    expect(summary, findsOneWidget);
    expect(
      find.descendant(of: summary, matching: find.text('GEB')),
      findsOneWidget,
    );
    final annualTexts = tester
        .widgetList<Text>(
          find.byWidgetPredicate(
            (w) =>
                w is Text &&
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'dividend-annual-',
                ),
          ),
        )
        .map((t) => _norm(t.data!))
        .toList();
    expect(annualTexts, ['133.300 \$', '36.000 \$']);
    expect(find.byKey(const Key('dividend-best-badge')), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    final saved =
        jsonDecode(prefs.getString(DividendComparatorStorage.storageKey)!)
            as Map<String, dynamic>;
    expect((saved['options'] as List).length, 2);
    expect(saved['amountToInvest'], 4000000);
  });

  testWidgets('agregar una empresa desde el formulario', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('dividend-amount-field')),
      '4000000',
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('dividend-add-button')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('dividend-form-name')), 'geb');
    await tester.enterText(
      find.byKey(const Key('dividend-form-price')),
      '3000',
    );
    await tester.enterText(
      find.byKey(const Key('dividend-form-dividend')),
      '25',
    );
    // Frecuencia por defecto: trimestral → 100 COP al año.
    await tester.ensureVisible(find.byKey(const Key('dividend-form-save')));
    await tester.tap(find.byKey(const Key('dividend-form-save')));
    await tester.pumpAndSettle();

    expect(find.text('GEB'), findsWidgets);
    final annual = tester.widget<Text>(
      find.byWidgetPredicate(
        (w) =>
            w is Text &&
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('dividend-annual-'),
      ),
    );
    expect(_norm(annual.data!), '133.300 \$');
  });

  testWidgets('carga lo guardado en el dispositivo', (tester) async {
    SharedPreferences.setMockInitialValues({
      DividendComparatorStorage.storageKey: jsonEncode({
        'amountToInvest': 4000000,
        'usdRate': 4000,
        'sort': 'name',
        'options': [
          {
            'id': 'a',
            'name': 'NVDACO',
            'price': 421360,
            'priceCurrency': 'cop',
            'dividendPerPayment': 0.25,
            'dividendCurrency': 'usd',
            'frequency': 'trimestral',
            'withholdingPercent': 0,
          },
        ],
      }),
    });

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('dividend-option-card-a')), findsOneWidget);
    expect(
      _norm(
        tester.widget<Text>(find.byKey(const Key('dividend-shares-a'))).data!,
      ),
      '9',
    );
    final chip = tester.widget<ChoiceChip>(
      find.byKey(const Key('dividend-sort-name')),
    );
    expect(chip.selected, isTrue);
  });
}
