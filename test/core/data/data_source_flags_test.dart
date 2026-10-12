import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseDataSource', () {
    test('parses supabase and http, ignoring case and whitespace', () {
      expect(parseDataSource('supabase'), DataSource.supabase);
      expect(parseDataSource(' Supabase '), DataSource.supabase);
      expect(parseDataSource('http'), DataSource.http);
      expect(parseDataSource('HTTP'), DataSource.http);
    });

    test('empty or unknown values yield null (no override)', () {
      expect(parseDataSource(''), isNull);
      expect(parseDataSource('postgres'), isNull);
    });
  });

  group('DataSourceFlags.resolve', () {
    test('defaults every repository to http with no defines', () {
      final flags = DataSourceFlags.resolve(all: '', byKey: const {});
      for (final key in RepoKey.values) {
        expect(flags.of(key), DataSource.http, reason: key.name);
      }
    });

    test('each key is independent', () {
      final flags = DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.accounts: 'supabase'},
      );
      expect(flags.of(RepoKey.accounts), DataSource.supabase);
      for (final key in RepoKey.values.where((k) => k != RepoKey.accounts)) {
        expect(flags.of(key), DataSource.http, reason: key.name);
      }
    });

    test('ALL overrides every per-key value', () {
      final flags = DataSourceFlags.resolve(
        all: 'supabase',
        byKey: const {RepoKey.budgets: 'http'},
      );
      for (final key in RepoKey.values) {
        expect(flags.of(key), DataSource.supabase, reason: key.name);
      }
    });

    test('unknown values fall back to the default', () {
      final flags = DataSourceFlags.resolve(
        all: 'nonsense',
        byKey: const {RepoKey.tax: 'nonsense'},
      );
      expect(flags.of(RepoKey.tax), DataSource.http);
    });
  });

  group('RepoKey', () {
    test('each key maps to its FZ_DS_ define name', () {
      expect(RepoKey.user.defineName, 'FZ_DS_USER');
      expect(RepoKey.accounts.defineName, 'FZ_DS_ACCOUNTS');
      expect(RepoKey.household.defineName, 'FZ_DS_HOUSEHOLD');
      expect(RepoKey.values.length, 10);
    });
  });

  group('dataSourceFlagsProvider', () {
    test('defaults to http for every repository without env vars', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final flags = container.read(dataSourceFlagsProvider);
      for (final key in RepoKey.values) {
        expect(flags.of(key), DataSource.http, reason: key.name);
      }
    });

    test('can be overridden in tests', () {
      final container = ProviderContainer(
        overrides: [
          dataSourceFlagsProvider.overrideWithValue(
            DataSourceFlags.resolve(
              all: '',
              byKey: const {RepoKey.vault: 'supabase'},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(
        container.read(dataSourceFlagsProvider).of(RepoKey.vault),
        DataSource.supabase,
      );
    });
  });
}
