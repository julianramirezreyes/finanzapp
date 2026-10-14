import 'package:finanzapp_v2/core/data/data_source_flags.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Repositories whose default has been flipped to supabase.
const _supabaseDefaults = {
  RepoKey.user,
  RepoKey.accounts,
  RepoKey.transactions,
  RepoKey.budgets,
  RepoKey.vault,
  RepoKey.assets,
  RepoKey.automation,
  RepoKey.tax,
  RepoKey.history,
  RepoKey.household,
};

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
    test(
      'defaults user, accounts, transactions, budgets, vault, assets, automation, tax, history and household to supabase',
      () {
        final flags = DataSourceFlags.resolve(all: '', byKey: const {});
        for (final key in _supabaseDefaults) {
          expect(flags.of(key), DataSource.supabase, reason: key.name);
        }
        for (final key in RepoKey.values.where(
          (k) => !_supabaseDefaults.contains(k),
        )) {
          expect(flags.of(key), DataSource.http, reason: key.name);
        }
      },
    );

    test('FZ_DS_HOUSEHOLD=http still overrides the supabase default', () {
      final flags = DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.household: 'http'},
      );
      expect(flags.of(RepoKey.household), DataSource.http);
      expect(flags.of(RepoKey.history), DataSource.supabase);
    });

    test('FZ_DS_HISTORY=http still overrides the supabase default', () {
      final flags = DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.history: 'http'},
      );
      expect(flags.of(RepoKey.history), DataSource.http);
      expect(flags.of(RepoKey.tax), DataSource.supabase);
      expect(flags.of(RepoKey.automation), DataSource.supabase);
    });

    test('FZ_DS_TAX=http still overrides the supabase default', () {
      final flags = DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.tax: 'http'},
      );
      expect(flags.of(RepoKey.tax), DataSource.http);
      expect(flags.of(RepoKey.automation), DataSource.supabase);
      expect(flags.of(RepoKey.history), DataSource.supabase);
    });

    test('FZ_DS_AUTOMATION=http still overrides the supabase default', () {
      final flags = DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.automation: 'http'},
      );
      expect(flags.of(RepoKey.automation), DataSource.http);
      expect(flags.of(RepoKey.vault), DataSource.supabase);
      expect(flags.of(RepoKey.assets), DataSource.supabase);
    });

    test('FZ_DS_VAULT=http still overrides the supabase default', () {
      final flags = DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.vault: 'http'},
      );
      expect(flags.of(RepoKey.vault), DataSource.http);
      expect(flags.of(RepoKey.assets), DataSource.supabase);
      expect(flags.of(RepoKey.budgets), DataSource.supabase);
    });

    test('FZ_DS_ASSETS=http still overrides the supabase default', () {
      final flags = DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.assets: 'http'},
      );
      expect(flags.of(RepoKey.assets), DataSource.http);
      expect(flags.of(RepoKey.vault), DataSource.supabase);
      expect(flags.of(RepoKey.budgets), DataSource.supabase);
    });

    test('FZ_DS_BUDGETS=http still overrides the supabase default', () {
      final flags = DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.budgets: 'http'},
      );
      expect(flags.of(RepoKey.budgets), DataSource.http);
      expect(flags.of(RepoKey.user), DataSource.supabase);
      expect(flags.of(RepoKey.accounts), DataSource.supabase);
      expect(flags.of(RepoKey.transactions), DataSource.supabase);
    });

    test('FZ_DS_TRANSACTIONS=http still overrides the supabase default', () {
      final flags = DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.transactions: 'http'},
      );
      expect(flags.of(RepoKey.transactions), DataSource.http);
      expect(flags.of(RepoKey.user), DataSource.supabase);
      expect(flags.of(RepoKey.accounts), DataSource.supabase);
    });

    test('FZ_DS_ACCOUNTS=http still overrides the supabase default', () {
      final flags = DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.accounts: 'http'},
      );
      expect(flags.of(RepoKey.accounts), DataSource.http);
      expect(flags.of(RepoKey.user), DataSource.supabase);
    });

    test('FZ_DS_USER=http still overrides the supabase default', () {
      final flags = DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.user: 'http'},
      );
      expect(flags.of(RepoKey.user), DataSource.http);
    });

    test('FZ_DS_ALL=http forces user back to http', () {
      final flags = DataSourceFlags.resolve(all: 'http', byKey: const {});
      for (final key in RepoKey.values) {
        expect(flags.of(key), DataSource.http, reason: key.name);
      }
    });

    test('each key is independent', () {
      final flags = DataSourceFlags.resolve(
        all: '',
        byKey: const {RepoKey.tax: 'supabase'},
      );
      expect(flags.of(RepoKey.tax), DataSource.supabase);
      for (final key in _supabaseDefaults) {
        expect(flags.of(key), DataSource.supabase, reason: key.name);
      }
      for (final key in RepoKey.values.where(
        (k) => k != RepoKey.tax && !_supabaseDefaults.contains(k),
      )) {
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
        byKey: const {
          RepoKey.household: 'nonsense',
          RepoKey.history: 'nonsense',
          RepoKey.tax: 'nonsense',
        },
      );
      expect(flags.of(RepoKey.household), DataSource.supabase);
      expect(flags.of(RepoKey.history), DataSource.supabase);
      expect(flags.of(RepoKey.tax), DataSource.supabase);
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
    test(
      'defaults user, accounts, transactions, budgets, vault, assets, automation, tax, history and household to supabase',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final flags = container.read(dataSourceFlagsProvider);
        for (final key in _supabaseDefaults) {
          expect(flags.of(key), DataSource.supabase, reason: key.name);
        }
        for (final key in RepoKey.values.where(
          (k) => !_supabaseDefaults.contains(k),
        )) {
          expect(flags.of(key), DataSource.http, reason: key.name);
        }
      },
    );

    test('can be overridden in tests', () {
      final container = ProviderContainer(
        overrides: [
          dataSourceFlagsProvider.overrideWithValue(
            DataSourceFlags.resolve(
              all: '',
              byKey: const {RepoKey.automation: 'supabase'},
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(
        container.read(dataSourceFlagsProvider).of(RepoKey.automation),
        DataSource.supabase,
      );
    });
  });
}
