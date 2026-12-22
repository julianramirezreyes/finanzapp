import 'package:finanzapp_v2/core/presentation/system_insets.dart';
import 'package:finanzapp_v2/features/settings/presentation/widgets/theme_toggle_card.dart';
import 'package:flutter/material.dart';
import 'package:finanzapp_v2/core/theme/app_colors.dart';
import 'package:finanzapp_v2/core/theme/app_spacing.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Configuración'),
        backgroundColor: isDark
            ? AppColors.surfaceDark
            : AppColors.surfaceLight,
      ),
      body: SingleChildScrollView(
        padding: scrollPaddingWithBottomInset(
          context,
          const EdgeInsets.all(AppSpacing.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [ThemeToggleCard()],
        ),
      ),
    );
  }
}
