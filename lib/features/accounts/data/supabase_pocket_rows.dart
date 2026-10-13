/// Table name and column list shared by the Supabase account and pocket
/// repositories.
const pocketsTable = 'finanzapp_pockets';
const pocketColumns = 'id,account_id,name,balance,created_at,updated_at';

/// Pocket timestamps read straight from the table carry no UTC offset (the
/// column stores UTC wall-clock time). Appends `Z` so they parse as UTC
/// instead of the device time zone; values that already carry an offset are
/// kept as they are.
Map<String, dynamic> normalizePocketRow(Map<String, dynamic> row) {
  return {
    ...row,
    'created_at': _asUtc(row['created_at']),
    'updated_at': _asUtc(row['updated_at']),
  };
}

final _hasOffset = RegExp(r'(Z|[+-]\d{2}(:?\d{2})?)$');

Object? _asUtc(Object? value) {
  if (value is! String || value.isEmpty) return value;
  if (_hasOffset.hasMatch(value)) return value;
  return '${value}Z';
}
