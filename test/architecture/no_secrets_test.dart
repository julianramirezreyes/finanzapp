import 'dart:convert';
import 'dart:io';

import 'package:finanzapp_v2/core/config/supabase_config.dart';
import 'package:flutter_test/flutter_test.dart';

/// X1.4 (CFG-2): the app is client-only, so nothing under `lib/` or the
/// committed config may carry a server-side secret. The Supabase anon key is a
/// public client key by design and is the only credential allowed in the repo.

/// Names of the secret kinds [findSecrets] detects.
const String kServiceRoleJwt = 'service_role_jwt';
const String kPostgresPassword = 'postgres_connection_password';
const String kSbSecretKey = 'sb_secret_key';
const String kPrivateLanIp = 'private_lan_ip';

final RegExp _jwt = RegExp(
  r'eyJ[A-Za-z0-9_-]+\.([A-Za-z0-9_-]+)\.[A-Za-z0-9_-]+',
);
final RegExp _postgresUrl = RegExp(
  r'postgres(?:ql)?://[^\s:@/]+:[^\s@/]+@',
  caseSensitive: false,
);
final RegExp _sbSecret = RegExp(r'sb_secret_[A-Za-z0-9_-]+');
final RegExp _lanIp = RegExp(
  r'(?<![\d.])(?:10\.\d{1,3}\.\d{1,3}\.\d{1,3}'
  r'|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}'
  r'|192\.168\.\d{1,3}\.\d{1,3})(?![\d.])',
);

/// Decodes the payload of a JWT, or null when it is not valid base64url JSON.
Map<String, dynamic>? decodeJwtPayload(String payloadSegment) {
  try {
    final decoded = utf8.decode(
      base64Url.decode(base64Url.normalize(payloadSegment)),
    );
    final json = jsonDecode(decoded);
    return json is Map<String, dynamic> ? json : null;
  } catch (_) {
    return null;
  }
}

/// Returns the kinds of server-side secrets found in [text] (empty = clean).
Set<String> findSecrets(String text) {
  final found = <String>{};
  for (final m in _jwt.allMatches(text)) {
    final payload = decodeJwtPayload(m.group(1)!);
    if (payload != null && payload['role'] == 'service_role') {
      found.add(kServiceRoleJwt);
    }
  }
  if (_postgresUrl.hasMatch(text)) found.add(kPostgresPassword);
  if (_sbSecret.hasMatch(text)) found.add(kSbSecretKey);
  if (_lanIp.hasMatch(text)) found.add(kPrivateLanIp);
  return found;
}

String _fakeJwt(Map<String, Object?> payload) {
  String enc(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${enc({'alg': 'HS256', 'typ': 'JWT'})}.${enc(payload)}.c2lnbmF0dXJl';
}

void main() {
  group('findSecrets (scanner, synthetic inputs only)', () {
    test('flags a service_role JWT', () {
      final text = "const k = '${_fakeJwt({'role': 'service_role'})}';";
      expect(findSecrets(text), contains(kServiceRoleJwt));
    });

    test('does not flag an anon JWT', () {
      final text = "const k = '${_fakeJwt({'role': 'anon'})}';";
      expect(findSecrets(text), isEmpty);
    });

    test('flags a postgres connection string with a password', () {
      expect(
        findSecrets('postgresql://app:hunter2@db.example.com:5432/postgres'),
        contains(kPostgresPassword),
      );
      expect(
        findSecrets('postgres://app:hunter2@db.example.com/postgres'),
        contains(kPostgresPassword),
      );
    });

    test('does not flag a postgres URL without credentials', () {
      expect(findSecrets('postgres://db.example.com:5432/postgres'), isEmpty);
    });

    test('flags an sb_secret_ key', () {
      expect(findSecrets('key=sb_secret_abc123XYZ'), contains(kSbSecretKey));
    });

    test('flags private LAN IP literals', () {
      expect(findSecrets('http://10.0.2.2:8080'), contains(kPrivateLanIp));
      expect(findSecrets('http://172.16.0.5'), contains(kPrivateLanIp));
      expect(findSecrets('http://172.31.255.1'), contains(kPrivateLanIp));
      expect(findSecrets('http://192.168.1.20:3000'), contains(kPrivateLanIp));
    });

    test('does not flag public or loopback addresses nor lookalikes', () {
      expect(findSecrets('http://127.0.0.1:54321'), isEmpty);
      expect(findSecrets('http://172.32.0.1'), isEmpty);
      expect(findSecrets('http://8.8.8.8'), isEmpty);
      expect(findSecrets('version 110.0.0.1.2'), isEmpty);
    });
  });

  group('repository scan', () {
    final files = <File>[
      ...Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => !f.path.contains('/.dart_tool/')),
      ...Directory('env').listSync().whereType<File>().where(
        (f) => f.path.endsWith('.example.json'),
      ),
      File('supabase/config.toml'),
    ].where((f) => f.existsSync()).toList();

    test('scans a meaningful set of files', () {
      expect(files.length, greaterThan(50));
      expect(files.map((f) => f.path), contains('supabase/config.toml'));
      expect(files.map((f) => f.path), contains('env/local.example.json'));
    });

    test('no server-side secret in lib/ or committed config', () {
      final offenders = <String, Set<String>>{};
      for (final f in files) {
        final String text;
        try {
          text = f.readAsStringSync();
        } on FileSystemException {
          continue; // binary asset
        } on FormatException {
          continue;
        }
        final hits = findSecrets(text);
        if (hits.isNotEmpty) offenders[f.path] = hits;
      }
      expect(offenders, isEmpty);
    });
  });

  group('supabase_config', () {
    test('the anon key constant decodes to role anon', () {
      final m = _jwt.firstMatch(kSupabaseAnonKey);
      expect(m, isNotNull);
      expect(decodeJwtPayload(m!.group(1)!)?['role'], 'anon');
    });

    test('a plain build (no --dart-define) uses the const defaults', () {
      if (!const bool.hasEnvironment('SUPABASE_URL')) {
        expect(kSupabaseUrl, kDefaultSupabaseUrl);
      }
      if (!const bool.hasEnvironment('SUPABASE_ANON_KEY')) {
        expect(kSupabaseAnonKey, kDefaultSupabaseAnonKey);
      }
      expect(kDefaultSupabaseUrl, startsWith('https://'));
      expect(kDefaultSupabaseAnonKey, isNotEmpty);
    });
  });
}
