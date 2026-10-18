import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// X1.1: the Go/Http transport and its per-repository flag plumbing are gone.
/// Repository providers return the Supabase implementations directly.
///
/// Dio/BackendConfig removal is guarded separately (X1.2).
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
}
