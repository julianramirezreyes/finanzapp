import 'package:finanzapp_v2/features/auth/data/user_repository.dart';
import 'package:finanzapp_v2/features/household/data/household_repository.dart';
import 'package:finanzapp_v2/features/household/domain/household.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final householdProvider = FutureProvider.autoDispose<Household?>((ref) async {
  final repository = ref.watch(householdRepositoryProvider);
  return repository.getMyHousehold();
});

/// The signed-in user's id, resolved through the user repository so it is
/// correct with either data source. The pending-household screen compares it
/// with the household's `user_b_id` to know whether the user is the invitee
/// (only the invitee may accept; the requester is `user_a`).
final householdCurrentUserIdProvider = FutureProvider.autoDispose<String>((
  ref,
) async {
  final profile = await ref.watch(userRepositoryProvider).getMe();
  return profile.id;
});
