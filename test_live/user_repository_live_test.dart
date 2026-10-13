import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/core/data/postgrest_failure_mapper.dart';
import 'package:finanzapp_v2/features/auth/data/supabase_user_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/live_harness.dart';

/// Live checks of the user/provisioning slice against the LOCAL stack.
///
/// Needs `supabase start` + migrations applied (`supabase db reset`) and
/// `--dart-define-from-file=env/local.json`. Never part of default
/// `flutter test`.
void main() {
  group('SupabaseUserRepository against the local stack', () {
    test(
      'signup creates no profile; sign-in provisioning does (AUTH-1)',
      () async {
        final a = await LiveHarness.signUp(
          fullName: 'Ana Live',
          provision: false,
        );

        final before = await a.client
            .from('finanzapp_users')
            .select('id')
            .eq('id', a.id);
        expect(before, isEmpty, reason: 'no trigger on auth.users');

        await SupabaseUserRepository(a.client).ensureProvisioned();

        final profile = await SupabaseUserRepository(a.client).getMe();

        expect(profile.id, a.id);
        expect(profile.email, a.email);
        expect(profile.fullName, 'Ana Live');
      },
    );

    test('ensureProvisioned is idempotent and keeps one row', () async {
      final a = await LiveHarness.signUp();
      final repo = SupabaseUserRepository(a.client);

      await repo.ensureProvisioned();
      await repo.ensureProvisioned();

      final rows = await a.client
          .from('finanzapp_users')
          .select('id')
          .eq('id', a.id);
      expect(rows, hasLength(1));
    });

    test('updateProfile changes only the caller (two users)', () async {
      final (a, b) = await LiveHarness.twoUsers();

      await SupabaseUserRepository(a.client).updateProfile(fullName: 'A Nuevo');

      expect(
        (await SupabaseUserRepository(a.client).getMe()).fullName,
        'A Nuevo',
      );
      expect(
        (await SupabaseUserRepository(b.client).getMe()).fullName,
        b.fullName,
      );
    });

    test("another user's profile is unreadable (AUTH-4)", () async {
      final (a, b) = await LiveHarness.twoUsers();

      final rows = await a.client
          .from('finanzapp_users')
          .select('id,email')
          .eq('id', b.id);

      expect(rows, isEmpty);
    });

    test('direct writes beyond full_name are denied', () async {
      final a = await LiveHarness.signUp();

      Object? caught;
      try {
        await a.client
            .from('finanzapp_users')
            .update({'email': 'hijack@example.com'})
            .eq('id', a.id);
      } catch (e) {
        caught = e;
      }

      expect(caught, isA<PostgrestException>());
      expect(mapPostgrestError(caught!), isA<ForbiddenFailure>());
    });

    test('anon without a session is denied', () async {
      Object? caught;
      try {
        await LiveHarness.anonClient().from('finanzapp_users').select('id');
      } catch (e) {
        caught = e;
      }

      expect(caught, isA<PostgrestException>());
      expect(mapPostgrestError(caught!), isA<ForbiddenFailure>());
    });
  }, skip: LiveHarness.skipReason);
}
