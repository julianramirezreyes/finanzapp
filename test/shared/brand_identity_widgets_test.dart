import 'package:finanzapp_v2/core/branding/bank_brand.dart';
import 'package:finanzapp_v2/core/branding/bank_brands.dart';
import 'package:finanzapp_v2/shared/ui/widgets/bank_avatar.dart';
import 'package:finanzapp_v2/shared/ui/widgets/branded_account_surface.dart';
import 'package:finanzapp_v2/shared/ui/widgets/branded_screen_background.dart';
import 'package:finanzapp_v2/shared/ui/widgets/branded_vault_header.dart';
import 'package:finanzapp_v2/shared/ui/widgets/vault_empty_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  bool dark = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? ThemeData.dark() : ThemeData.light(),
      home: Scaffold(body: Center(child: child)),
    ),
  );
  await tester.pump(const Duration(milliseconds: 16));
}

const _watermark = ValueKey('brand-watermark');

void main() {
  group('BrandedAccountSurface watermark', () {
    testWidgets('marca con asset (Binance) dibuja watermark svg', (t) async {
      await _pump(
        t,
        const BrandedAccountSurface(name: 'Binance', child: Text('x')),
      );
      expect(find.byKey(_watermark), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_watermark),
          matching: find.byType(SvgPicture),
        ),
        findsOneWidget,
      );
    });

    testWidgets('marca sin asset (Santander) dibuja monograma', (t) async {
      await _pump(
        t,
        const BrandedAccountSurface(name: 'Santander', child: Text('x')),
      );
      expect(find.byKey(_watermark), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(_watermark), matching: find.text('SA')),
        findsOneWidget,
      );
    });

    testWidgets('marca con icono (Billetera) dibuja icono sin asset', (
      t,
    ) async {
      await _pump(
        t,
        const BrandedAccountSurface(name: 'Billetera', child: Text('x')),
      );
      expect(
        find.descendant(
          of: find.byKey(_watermark),
          matching: find.byIcon(Icons.account_balance_wallet),
        ),
        findsOneWidget,
      );
    });

    testWidgets('tipo cash sin marca usa el icono de billetera', (t) async {
      await _pump(
        t,
        const BrandedAccountSurface(
          name: 'Mi plata',
          type: 'cash',
          child: Text('x'),
        ),
      );
      expect(
        find.descendant(
          of: find.byKey(_watermark),
          matching: find.byIcon(Icons.account_balance_wallet),
        ),
        findsOneWidget,
      );
    });

    testWidgets('nombre desconocido sin tipo cash: sin watermark', (t) async {
      await _pump(
        t,
        const BrandedAccountSurface(name: 'Banco Raro', child: Text('x')),
      );
      expect(find.byKey(_watermark), findsNothing);
      await _pump(
        t,
        const BrandedAccountSurface(
          name: 'Banco Raro',
          type: 'savings',
          child: Text('x'),
        ),
      );
      expect(find.byKey(_watermark), findsNothing);
    });
  });

  group('BankAvatar', () {
    test('glyph: marca clara -> oscuro, marca oscura -> blanco', () {
      expect(detectBrand('Binance')!.glyphColor, isNot(Colors.white));
      expect(detectBrand('Wise')!.glyphColor, isNot(Colors.white));
      expect(detectBrand('Visa')!.glyphColor, Colors.white);
      expect(detectBrand('Stripe')!.glyphColor, Colors.white);
    });

    testWidgets('logo tintable: chip del color de marca y svg tintado', (
      t,
    ) async {
      await _pump(t, const BankAvatar(name: 'Visa', type: 'credit'));
      final brand = detectBrand('Visa')!;
      final svg = t.widget<SvgPicture>(find.byType(SvgPicture));
      expect(
        svg.colorFilter,
        ColorFilter.mode(brand.glyphColor, BlendMode.srcIn),
      );
      final chip = t
          .widgetList<Container>(find.byType(Container))
          .firstWhere(
            (c) =>
                c.decoration is BoxDecoration &&
                (c.decoration as BoxDecoration).color == brand.primary,
          );
      expect(chip, isNotNull);
    });

    testWidgets('marca clara (Binance): glifo oscuro sobre chip amarillo', (
      t,
    ) async {
      await _pump(
        t,
        const BankAvatar(name: 'Binance', type: 'investment'),
        dark: true,
      );
      final brand = detectBrand('Binance')!;
      final svg = t.widget<SvgPicture>(find.byType(SvgPicture));
      expect(
        svg.colorFilter,
        ColorFilter.mode(brand.glyphColor, BlendMode.srcIn),
      );
      expect(brand.glyphColor.computeLuminance(), lessThan(0.2));
    });

    testWidgets('logos originales (Nequi) no se tintan', (t) async {
      await _pump(t, const BankAvatar(name: 'Nequi', type: 'savings'));
      expect(t.widget<SvgPicture>(find.byType(SvgPicture)).colorFilter, isNull);
    });

    testWidgets('marca con icono sin asset (Billetera): icono, sin svg', (
      t,
    ) async {
      await _pump(t, const BankAvatar(name: 'Billetera', type: 'cash'));
      expect(find.byType(SvgPicture), findsNothing);
      expect(find.byIcon(Icons.account_balance_wallet), findsOneWidget);
    });

    testWidgets('marca solo monograma (Santander)', (t) async {
      await _pump(t, const BankAvatar(name: 'Santander', type: 'checking'));
      expect(find.text('SA'), findsOneWidget);
    });

    testWidgets('tipo cash con nombre desconocido usa icono de billetera', (
      t,
    ) async {
      await _pump(t, const BankAvatar(name: 'Mi plata', type: 'cash'));
      expect(find.byIcon(Icons.account_balance_wallet), findsOneWidget);
    });
  });

  group('otras superficies con marcas nuevas', () {
    for (final dark in [false, true]) {
      for (final n in ['Binance', 'Santander', 'Billetera', 'Visa']) {
        testWidgets(
          'header/fondo/bóveda vacía: $n (${dark ? 'dark' : 'light'})',
          (t) async {
            await t.binding.setSurfaceSize(const Size(400, 1500));
            addTearDown(() => t.binding.setSurfaceSize(null));
            await _pump(
              t,
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BrandedVaultHeader(name: n, subtitle: 's', total: 't'),
                  SizedBox(
                    height: 200,
                    child: BrandedScreenBackground(
                      name: n,
                      child: const Text('x'),
                    ),
                  ),
                  SizedBox(
                    height: 460,
                    child: VaultEmptyState(accountName: n, onAddItem: () {}),
                  ),
                ],
              ),
              dark: dark,
            );
            expect(t.takeException(), isNull);
          },
        );
      }
    }
  });

  group('grid de todas las marcas', () {
    for (final dark in [false, true]) {
      testWidgets(
        'renderiza todas sin excepciones (${dark ? 'dark' : 'light'})',
        (t) async {
          await t.binding.setSurfaceSize(const Size(400, 4000));
          addTearDown(() => t.binding.setSurfaceSize(null));
          await _pump(
            t,
            SingleChildScrollView(
              child: Column(
                children: [
                  for (final BankBrand b in kBankBrands)
                    BrandedAccountSurface(
                      name: b.displayName,
                      child: Row(
                        children: [
                          BankAvatar(name: b.displayName, type: 'checking'),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              b.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            dark: dark,
          );
          await t.pump(const Duration(milliseconds: 100));
          expect(t.takeException(), isNull);
          expect(find.byKey(_watermark), findsNWidgets(kBankBrands.length));
        },
      );
    }
  });
}
