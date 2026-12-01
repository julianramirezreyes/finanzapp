import 'dart:convert';

import 'package:finanzapp_v2/features/trades/domain/trade_item.dart';
import 'package:http/http.dart' as http;

/// Official Colombian TRM for [day], in pesos per dollar. The rate is
/// published once a day by the Superintendencia Financiera, with no key.
/// Returns null when the service does not answer; the person can type it.
Future<double?> fetchOfficialTrm(DateTime day) async {
  final iso = tradeDateIso(day);
  final cached = _cache[iso];
  if (cached != null) return cached;
  final filter =
      "vigenciadesde <= '${iso}T00:00:00.000' AND vigenciahasta >= '${iso}T00:00:00.000'";
  final uri = Uri.https('www.datos.gov.co', '/resource/32sa-8pi3.json', {
    r'$where': filter,
    r'$limit': '1',
  });
  try {
    final response = await http
        .get(uri, headers: const {'User-Agent': 'finanzapp'})
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) return null;
    final rows = jsonDecode(response.body);
    if (rows is! List || rows.isEmpty) return null;
    final raw = rows.first;
    if (raw is! Map) return null;
    final value = double.tryParse('${raw['valor']}');
    if (value == null || value <= 0) return null;
    _cache[iso] = value;
    return value;
  } catch (_) {
    return null;
  }
}

final Map<String, double> _cache = {};
