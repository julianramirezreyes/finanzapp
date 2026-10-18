import 'package:finanzapp_v2/features/settings/presentation/settings_screen.dart';
import 'package:finanzapp_v2/features/settings/presentation/widgets/theme_toggle_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('settings only shows the theme card, no backend section', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: SettingsScreen())),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ThemeToggleCard), findsOneWidget);
    expect(find.textContaining('Backend'), findsNothing);
    expect(find.textContaining('backend'), findsNothing);
  });
}
