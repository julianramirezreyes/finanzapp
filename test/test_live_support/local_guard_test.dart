import 'package:flutter_test/flutter_test.dart';

import '../../test_live/support/local_guard.dart';

void main() {
  group('isLocalSupabaseUrl', () {
    test('accepts the local stack on loopback hosts', () {
      expect(isLocalSupabaseUrl('http://127.0.0.1:54321'), isTrue);
      expect(isLocalSupabaseUrl('http://localhost:54321'), isTrue);
      expect(isLocalSupabaseUrl('http://[::1]:54321'), isTrue);
    });

    test('rejects hosted projects and look-alike hosts', () {
      expect(isLocalSupabaseUrl('https://abcdefgh.supabase.co'), isFalse);
      expect(isLocalSupabaseUrl('https://localhost.evil.example'), isFalse);
      expect(isLocalSupabaseUrl('http://127.0.0.1.evil.example'), isFalse);
    });

    test('rejects empty and malformed values', () {
      expect(isLocalSupabaseUrl(''), isFalse);
      expect(isLocalSupabaseUrl('not a url'), isFalse);
    });
  });

  group('LiveConfig.resolve', () {
    test('is skipped with a hint when url or key is missing', () {
      final config = LiveConfig.resolve(url: '', anonKey: '');

      expect(config.skipReason, contains('env/local.json'));
      expect(config.isUsable, isFalse);
    });

    test('refuses a non-local url so throwaway users never hit prod', () {
      final config = LiveConfig.resolve(
        url: 'https://abcdefgh.supabase.co',
        anonKey: 'k',
      );

      expect(config.skipReason, contains('local'));
      expect(config.isUsable, isFalse);
    });

    test('is usable for a local url with a key', () {
      final config = LiveConfig.resolve(
        url: 'http://127.0.0.1:54321',
        anonKey: 'k',
      );

      expect(config.skipReason, isNull);
      expect(config.isUsable, isTrue);
      expect(config.url, 'http://127.0.0.1:54321');
    });
  });
}
