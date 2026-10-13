import 'package:finanzapp_v2/features/accounts/data/supabase_pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket_repository.dart';

import '../../support/fake_supabase_http.dart';
import '../pocket_contract.dart';

/// Drives [SupabasePocketRepository] through a [FakeSupabaseHttp] transport.
class SupabasePocketDriver implements PocketContractDriver {
  @override
  String get name => 'SupabasePocketRepository';

  @override
  String? get skipReason => null;

  Future<PocketRepository> _repo(FakeResponse reply) async {
    final fake = FakeSupabaseHttp()..enqueue(reply);
    await fake.signInAs('u-session');
    return SupabasePocketRepository(fake.client);
  }

  @override
  Future<PocketRepository> withPockets(List<Pocket> pockets) =>
      _repo(FakeResponse.json(pockets.map((p) => p.toJson()).toList()));

  /// RPCs answer with the pocket as a JSON object.
  @override
  Future<PocketRepository> afterBalanceChange(Pocket pocket) =>
      _repo(FakeResponse.json(pocket.toJson()));

  /// The rename is a PostgREST UPDATE ... RETURNING: a one-element array.
  @override
  Future<PocketRepository> afterRename(Pocket pocket) =>
      _repo(FakeResponse.json([pocket.toJson()]));

  @override
  Future<PocketRepository> failing() =>
      _repo(FakeResponse.error(500, code: 'XX000', message: 'internal error'));
}
