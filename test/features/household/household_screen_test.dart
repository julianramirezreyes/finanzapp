import 'package:finanzapp_v2/core/data/data_failure.dart';
import 'package:finanzapp_v2/features/auth/data/user_repository.dart';
import 'package:finanzapp_v2/features/auth/domain/user_profile.dart';
import 'package:finanzapp_v2/features/auth/presentation/auth_controller.dart';
import 'package:finanzapp_v2/features/budgets/data/budget_config_provider.dart';
import 'package:finanzapp_v2/features/household/data/household_repository.dart';
import 'package:finanzapp_v2/features/household/data/household_snapshot_repository.dart';
import 'package:finanzapp_v2/features/household/domain/household.dart';
import 'package:finanzapp_v2/features/household/presentation/household_history_screen.dart';
import 'package:finanzapp_v2/features/household/presentation/household_screen.dart';
import 'package:finanzapp_v2/features/periods/data/periods_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../support/budgets_tab_harness.dart';
import '../../support/fakes/fake_household_repository.dart';
import '../../support/fakes/fake_household_snapshot_repository.dart';
import '../../support/fakes/fake_user_repository.dart';

/// A PENDING household requested by `user-a` for `user-b` (the requester is
/// always `user_a`, the invitee `user_b`).
Household _pending() => Household(
  id: 'house-0001-aaaa',
  userAId: 'user-a',
  userBId: 'user-b',
  userAEmail: 'a@test.local',
  userBEmail: 'b@test.local',
  status: 'pending',
  createdAt: DateTime(2026, 10, 14),
);

void main() {
  const acceptLabel = 'Aceptar Invitación';

  Future<FakeHouseholdRepository> openPending(
    WidgetTester tester, {
    required FakeUserRepository users,
  }) async {
    final households = FakeHouseholdRepository(household: _pending());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          householdRepositoryProvider.overrideWithValue(households),
          userRepositoryProvider.overrideWithValue(users),
        ],
        child: const MaterialApp(home: HouseholdScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return households;
  }

  group('pending household', () {
    testWidgets('the invitee sees the accept button and can accept', (
      tester,
    ) async {
      final households = await openPending(
        tester,
        users: FakeUserRepository(
          profile: const UserProfile(id: 'user-b', email: 'b@test.local'),
        ),
      );

      expect(find.text(acceptLabel), findsOneWidget);

      await tester.tap(find.text(acceptLabel));
      await tester.pumpAndSettle();

      expect(households.accepted, ['house-0001-aaaa']);
    });

    testWidgets('the requester does NOT see the accept button', (tester) async {
      await openPending(
        tester,
        users: FakeUserRepository(
          profile: const UserProfile(id: 'user-a', email: 'a@test.local'),
        ),
      );

      expect(find.text(acceptLabel), findsNothing);
      expect(find.textContaining('Esperando confirmación'), findsOneWidget);
    });

    testWidgets('while the user is unknown the accept button is hidden', (
      tester,
    ) async {
      await openPending(
        tester,
        users: FakeUserRepository(error: Exception('offline')),
      );

      expect(find.text(acceptLabel), findsNothing);
    });
  });

  group('household history without a snapshot', () {
    setUp(() async {
      await initializeDateFormatting('es_CO');
    });

    testWidgets(
      'a NotFoundFailure with any text shows the "start month" empty state',
      (tester) async {
        final household = fakeHousehold(userAId: 'user-a', userBId: 'user-b');
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              userRepositoryProvider.overrideWithValue(FakeUserRepository()),
              userProvider.overrideWithValue(fakeUser(id: 'user-a')),
              householdSnapshotRepositoryProvider.overrideWithValue(
                FakeHouseholdSnapshotRepository(
                  error: const NotFoundFailure('Este mes no tiene historial'),
                ),
              ),
              periodsListProvider(household.id).overrideWith((ref) async => []),
              budgetConfigProvider((
                type: 'household',
                householdId: household.id,
              )).overrideWith(
                (ref) async => fakeHouseholdConfig(householdId: household.id),
              ),
            ],
            child: MaterialApp(
              home: HouseholdHistoryScreen(household: household),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Este mes no ha sido iniciado.'), findsOneWidget);
        expect(find.text('Iniciar Historial'), findsOneWidget);
      },
    );
  });
}
