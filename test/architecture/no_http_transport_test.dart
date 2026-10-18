import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// X1.1: the Go/Http transport and its per-repository flag plumbing are gone.
/// Repository providers return the Supabase implementations directly.
///
/// X1.2: Dio, BackendConfig and the settings backend card are gone too.
void main() {
  final libFiles = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  test('no Http repository implementation remains under lib/', () {
    final offenders = libFiles
        .map((f) => f.path)
        .where(
          (p) => RegExp(r'(^|/)http_[a-z_]+_repository\.dart$').hasMatch(p),
        )
        .toList();
    expect(offenders, isEmpty);
  });

  test('data source flag plumbing and dio failure mapper are deleted', () {
    expect(File('lib/core/data/data_source_flags.dart').existsSync(), isFalse);
    expect(File('lib/core/data/dio_failure_mapper.dart').existsSync(), isFalse);
  });

  test('no file under lib/ references the data source flags', () {
    final pattern = RegExp(
      r'DataSourceFlags|dataSourceFlagsProvider|RepoKey|DataSource\.',
    );
    final offenders = libFiles
        .where((f) => pattern.hasMatch(f.readAsStringSync()))
        .map((f) => f.path)
        .toList();
    expect(offenders, isEmpty);
  });

  final testFiles = Directory('test')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();
  // The guards name the forbidden strings themselves (patterns and scanner
  // fixtures), so they are excluded from the scan.
  const guards = [
    'test/architecture/no_http_transport_test.dart',
    'test/architecture/ui_transport_independence_test.dart',
  ];
  final scanned = [
    ...libFiles,
    ...testFiles,
  ].where((f) => !guards.contains(f.path));

  test('no lib/ or test/ file imports dio or references its wiring', () {
    final pattern = RegExp(
      r'package:dio/|\bdioProvider\b|\bBackendConfig\w*|\bbackendConfig\w*|'
      r'\bDioClientNotifier\b|\bbaseUrlProvider\b|\bbackendHealthProvider\b',
    );
    final offenders = scanned
        .where((f) => pattern.hasMatch(f.readAsStringSync()))
        .map((f) => f.path)
        .toList();
    expect(offenders, isEmpty);
  });

  test('dio and backend configuration files are deleted', () {
    const deleted = [
      'lib/core/network/dio_client.dart',
      'lib/core/config/backend_config.dart',
      'lib/core/config/backend_config_provider.dart',
      'lib/features/settings/presentation/widgets/backend_config_card.dart',
      'test/support/fake_dio_adapter.dart',
    ];
    final existing = deleted.where((p) => File(p).existsSync()).toList();
    expect(existing, isEmpty);
  });

  test('pubspec.yaml no longer depends on dio', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(RegExp(r'^\s*dio:', multiLine: true).hasMatch(pubspec), isFalse);
  });
}
