import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// SDA-1: UI code must not depend on the transport (Dio / Supabase).
///
/// Presentation and controller files talk to repository interfaces; only the
/// data layer (and core wiring) may import the transport packages.
const _forbiddenImports = <String>[
  'package:dio/',
  'package:supabase_flutter/',
  'package:supabase/',
];

/// Files allowed to import a transport package, each with the reason and the
/// task that removes the exception.
const _allowlist = <String, String>{
  // Auth is the session boundary: it owns the Supabase client.
  'lib/features/auth/presentation/auth_controller.dart': 'auth boundary',
  // Go-backend connectivity UI; deleted with the Go API (X1.2 / X1.3).
  'lib/features/settings/presentation/widgets/backend_config_card.dart':
      'removed in X1.2',
  'lib/features/splash/presentation/splash_health_notifier.dart':
      'replaced by SplashBootstrapNotifier in X1.3',
};

bool _isUiFile(String path) =>
    path.contains('/presentation/') || path.contains('/controllers/');

/// Returns `path: import` entries for UI files that import a forbidden package.
List<String> findTransportImports(
  Iterable<MapEntry<String, String>> filesByPath,
) {
  final violations = <String>[];
  for (final file in filesByPath) {
    if (!_isUiFile(file.key) || _allowlist.containsKey(file.key)) continue;
    for (final line in file.value.split('\n')) {
      final trimmed = line.trimLeft();
      if (!(trimmed.startsWith('import ') || trimmed.startsWith('export '))) {
        continue;
      }
      for (final forbidden in _forbiddenImports) {
        if (trimmed.contains(forbidden)) {
          violations.add('${file.key}: ${trimmed.trim()}');
        }
      }
    }
  }
  return violations;
}

void main() {
  test('scanner flags a presentation file importing a transport package', () {
    final violations = findTransportImports([
      const MapEntry(
        'lib/features/x/presentation/x_screen.dart',
        "import 'package:dio/dio.dart';\nimport 'package:flutter/material.dart';",
      ),
      const MapEntry(
        'lib/features/x/data/http_x_repository.dart',
        "import 'package:dio/dio.dart';",
      ),
      const MapEntry(
        'lib/features/x/controllers/x_controller.dart',
        "import 'package:supabase_flutter/supabase_flutter.dart';",
      ),
    ]);

    expect(violations, hasLength(2));
    expect(violations.first, contains('x_screen.dart'));
    expect(violations.last, contains('x_controller.dart'));
  });

  test('every allowlisted exception still exists and still needs it', () {
    for (final path in _allowlist.keys) {
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: '$path was removed: drop it');
      final imports = file
          .readAsStringSync()
          .split('\n')
          .any((l) => _forbiddenImports.any(l.contains));
      expect(imports, isTrue, reason: '$path is clean now: drop it');
    }
  });

  test('no UI file under lib/features imports dio or supabase_flutter', () {
    final files = Directory('lib/features')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .map((f) => MapEntry(f.path, f.readAsStringSync()));

    expect(
      findTransportImports(files),
      isEmpty,
      reason: 'UI must depend on repository interfaces, not on the transport',
    );
  });
}
