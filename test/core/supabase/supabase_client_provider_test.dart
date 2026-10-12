import 'package:finanzapp_v2/core/supabase/supabase_client_provider.dart'
    as core;
import 'package:finanzapp_v2/features/auth/presentation/auth_controller.dart'
    as auth;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('auth_controller re-exports the core supabaseClientProvider', () {
    expect(
      identical(core.supabaseClientProvider, auth.supabaseClientProvider),
      isTrue,
    );
  });
}
