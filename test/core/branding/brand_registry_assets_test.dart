import 'dart:io';

import 'package:finanzapp_v2/core/branding/bank_brands.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final pubspec = File('pubspec.yaml').readAsStringSync();

  test(
    'cada asset registrado existe, está bajo assets/brands/ y declarado',
    () {
      expect(
        RegExp(
          r'^\s*-\s*assets/brands/\s*$',
          multiLine: true,
        ).hasMatch(pubspec),
        isTrue,
      );
      for (final b in kBankBrands.where((b) => b.asset != null)) {
        expect(b.asset, startsWith('assets/brands/'));
        expect(
          File(b.asset!).existsSync(),
          isTrue,
          reason: 'falta ${b.asset} (${b.id})',
        );
      }
    },
  );

  test(
    'las marcas tintables usan un svg monocromo; el resto conserva color',
    () {
      for (final b in kBankBrands.where((b) => b.tintLogo)) {
        expect(b.asset, endsWith('.svg'), reason: b.id);
      }
      expect(kBankBrands.where((b) => b.tintLogo).length, 22);
    },
  );

  test('cada asset del registro tiene al menos una marca', () {
    final registered = kBankBrands
        .map((b) => b.asset)
        .whereType<String>()
        .toSet();
    final onDisk = Directory('assets/brands')
        .listSync()
        .whereType<File>()
        .map((f) => 'assets/brands/${f.uri.pathSegments.last}')
        .where((p) => p.endsWith('.svg') || p.endsWith('.png'))
        .toSet();
    expect(
      onDisk.difference(registered),
      isEmpty,
      reason: 'archivos huérfanos en assets/brands',
    );
  });

  group('todos los svg de assets/brands renderizan tintados', () {
    final svgs =
        Directory('assets/brands')
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.svg'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));

    for (final f in svgs) {
      final name = f.uri.pathSegments.last;
      testWidgets(name, (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: 48,
                height: 48,
                child: SvgPicture.asset(
                  'assets/brands/$name',
                  colorFilter: const ColorFilter.mode(
                    Colors.red,
                    BlendMode.srcIn,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
      });
    }
  });
}
