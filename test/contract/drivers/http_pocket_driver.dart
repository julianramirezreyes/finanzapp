import 'package:finanzapp_v2/features/accounts/data/http_pocket_repository.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket.dart';
import 'package:finanzapp_v2/features/accounts/domain/pocket_repository.dart';

import '../../support/fake_dio_adapter.dart';
import '../pocket_contract.dart';

/// Drives [HttpPocketRepository] through a [FakeDioAdapter] transport.
class HttpPocketDriver implements PocketContractDriver {
  @override
  String get name => 'HttpPocketRepository';

  @override
  String? get skipReason => null;

  PocketRepository _repo(FakeDioAdapter adapter) =>
      HttpPocketRepository(buildFakeDio(adapter));

  @override
  Future<PocketRepository> withPockets(List<Pocket> pockets) async => _repo(
    FakeDioAdapter(
      statusCode: 200,
      responseList: pockets.map((p) => p.toJson()).toList(),
    ),
  );

  @override
  Future<PocketRepository> afterBalanceChange(Pocket pocket) async =>
      _repo(FakeDioAdapter(statusCode: 200, responseJson: pocket.toJson()));

  @override
  Future<PocketRepository> afterRename(Pocket pocket) =>
      afterBalanceChange(pocket);

  @override
  Future<PocketRepository> failing() async =>
      _repo(FakeDioAdapter(statusCode: 500, responseJson: {}));
}
