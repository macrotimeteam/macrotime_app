import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';

abstract final class AppTheme {
  static ThemeData get light => ThemeData(
        useMaterial3: true,
        fontFamily: AppFonts.family,
        scaffoldBackgroundColor: AppColors.ivory,
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.pine,
          brightness: Brightness.light,
          primary: AppColors.pine,
          onSurface: AppColors.charcoal,
        ),
        textTheme: const TextTheme(
          headlineSmall: AppFonts.sectionHeading,
          bodyLarge: AppFonts.body,
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: Colors.white,
          indicatorColor: AppColors.pine.withValues(alpha: 0.12),
          labelTextStyle: const WidgetStatePropertyAll(
            AppFonts.navigationLabel,
          ),
        ),
      );
}
