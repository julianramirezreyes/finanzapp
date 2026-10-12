import 'package:finanzapp_v2/features/auth/data/user_repository.dart';
import 'package:finanzapp_v2/features/auth/domain/user_profile.dart';
import 'package:finanzapp_v2/features/auth/presentation/auth_controller.dart';
import 'package:finanzapp_v2/features/budgets/data/budget_config_provider.dart';
import 'package:finanzapp_v2/features/household/presentation/household_history_screen.dart';
import 'package:finanzapp_v2/features/periods/data/periods_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../support/budgets_tab_harness.dart';
import '../../support/fakes/fake_user_repository.dart';

void main() {
  setUp(() async {
    await initializeDateFormatting('es_CO');
  });

  Future<void> openMembers(
    WidgetTester tester,
    FakeUserRepository users,
  ) async {
    final household = fakeHousehold(userAId: 'user-a', userBId: 'user-b');
    final now = DateTime.now();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userRepositoryProvider.overrideWithValue(users),
          userProvider.overrideWithValue(fakeUser(id: 'user-a')),
          periodsListProvider(household.id).overrideWith((ref) async => []),
          householdSnapshotProvider((
            householdId: household.id,
            year: now.year,
            month: now.month,
          )).overrideWith((ref) async => throw Exception('no snapshot')),
          budgetConfigProvider((
            type: 'household',
            householdId: household.id,
          )).overrideWith(
            (ref) async => fakeHouseholdConfig(householdId: household.id),
          ),
        ],
        child: MaterialApp(home: HouseholdHistoryScreen(household: household)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.people_outline));
    await tester.pumpAndSettle();
  }

  testWidgets('members dialog resolves the current user via UserRepository', (
    tester,
  ) async {
    await openMembers(
      tester,
      FakeUserRepository(
        profile: const UserProfile(id: 'user-a', email: 'a@test.local'),
      ),
    );

    expect(find.text('Gestionar Miembros'), findsOneWidget);
    // user-a is the household admin and the signed-in user: marked "Tú".
    expect(find.text('Tú'), findsOneWidget);
  });

  testWidgets('members dialog reports a profile load failure', (tester) async {
    await openMembers(tester, FakeUserRepository(error: Exception('boom')));

    expect(find.text('Failed to load user info'), findsOneWidget);
  });
}
