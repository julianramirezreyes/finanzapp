import 'package:finanzapp_v2/features/dashboard/presentation/net_worth_visibility.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a hidden card stays hidden the next time the app opens', () async {
    SharedPreferences.setMockInitialValues({
      NetWorthHiddenNotifier.storageKey: true,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(netWorthHiddenProvider), isFalse);
    await container.read(netWorthHiddenProvider.notifier).ready;

    expect(container.read(netWorthHiddenProvider), isTrue);
  });

  test('showing the card again is remembered', () async {
    SharedPreferences.setMockInitialValues({
      NetWorthHiddenNotifier.storageKey: true,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(netWorthHiddenProvider.notifier).ready;

    await container.read(netWorthHiddenProvider.notifier).toggle();

    expect(container.read(netWorthHiddenProvider), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(NetWorthHiddenNotifier.storageKey), isFalse);
  });
}
