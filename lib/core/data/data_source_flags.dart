import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Which backend a repository talks to during the Go -> Supabase migration.
enum DataSource { http, supabase }

/// Repository groups that can be switched independently.
///
/// Each key maps to a `--dart-define=FZ_DS_<NAME>=supabase|http` build flag.
enum RepoKey {
  user('FZ_DS_USER'),
  accounts('FZ_DS_ACCOUNTS'), // accounts + pockets
  transactions('FZ_DS_TRANSACTIONS'),
  budgets('FZ_DS_BUDGETS'), // budgets + budget config
  vault('FZ_DS_VAULT'),
  assets('FZ_DS_ASSETS'),
  automation('FZ_DS_AUTOMATION'),
  tax('FZ_DS_TAX'),
  history('FZ_DS_HISTORY'),
  household('FZ_DS_HOUSEHOLD'); // household + snapshots + periods

  const RepoKey(this.defineName);

  final String defineName;
}

/// Parses a build-define value. Returns null for empty or unknown values so the
/// caller keeps its default instead of failing a build on a typo.
DataSource? parseDataSource(String raw) {
  switch (raw.trim().toLowerCase()) {
    case 'http':
      return DataSource.http;
    case 'supabase':
      return DataSource.supabase;
    default:
      return null;
  }
}

/// Per-repository data source selection, fixed at build time.
///
/// Cutting a repository over is a one-line change to [_defaults]; rolling back
/// is a rebuild with `--dart-define=FZ_DS_<KEY>=http`.
class DataSourceFlags {
  const DataSourceFlags._(this._byRepo);

  /// Builds the flags from raw define strings. [all] (`FZ_DS_ALL`) wins over
  /// every per-key value; unknown values fall back to the default.
  factory DataSourceFlags.resolve({
    required String all,
    required Map<RepoKey, String> byKey,
  }) {
    final forced = parseDataSource(all);
    return DataSourceFlags._({
      for (final key in RepoKey.values)
        key:
            forced ??
            parseDataSource(byKey[key] ?? '') ??
            _defaults[key] ??
            DataSource.http,
    });
  }

  /// Reads the `FZ_DS_*` defines. `String.fromEnvironment` only works with
  /// const literal keys, so every key is listed explicitly.
  factory DataSourceFlags.fromEnvironment() => DataSourceFlags.resolve(
    all: const String.fromEnvironment('FZ_DS_ALL'),
    byKey: const {
      RepoKey.user: String.fromEnvironment('FZ_DS_USER'),
      RepoKey.accounts: String.fromEnvironment('FZ_DS_ACCOUNTS'),
      RepoKey.transactions: String.fromEnvironment('FZ_DS_TRANSACTIONS'),
      RepoKey.budgets: String.fromEnvironment('FZ_DS_BUDGETS'),
      RepoKey.vault: String.fromEnvironment('FZ_DS_VAULT'),
      RepoKey.assets: String.fromEnvironment('FZ_DS_ASSETS'),
      RepoKey.automation: String.fromEnvironment('FZ_DS_AUTOMATION'),
      RepoKey.tax: String.fromEnvironment('FZ_DS_TAX'),
      RepoKey.history: String.fromEnvironment('FZ_DS_HISTORY'),
      RepoKey.household: String.fromEnvironment('FZ_DS_HOUSEHOLD'),
    },
  );

  /// Defaults per repository; anything missing is [DataSource.http].
  static const Map<RepoKey, DataSource> _defaults = {
    RepoKey.user: DataSource.supabase,
    RepoKey.accounts: DataSource.supabase,
    RepoKey.transactions: DataSource.supabase,
    RepoKey.budgets: DataSource.supabase,
    RepoKey.vault: DataSource.supabase,
    RepoKey.assets: DataSource.supabase,
    RepoKey.automation: DataSource.supabase,
    RepoKey.tax: DataSource.supabase,
    RepoKey.history: DataSource.supabase,
    RepoKey.household: DataSource.supabase,
  };

  final Map<RepoKey, DataSource> _byRepo;

  DataSource of(RepoKey key) => _byRepo[key] ?? DataSource.http;
}

final dataSourceFlagsProvider = Provider<DataSourceFlags>(
  (ref) => DataSourceFlags.fromEnvironment(),
  name: 'dataSourceFlagsProvider',
);
