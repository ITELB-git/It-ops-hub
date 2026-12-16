import 'package:flutter/material.dart';

/// ITMS palette: deep "network operations" navy with a cyan signal colour,
/// the same family as the login screen.
class AppColors {
  static const ink = Color(0xFF081A2C);
  static const navy = Color(0xFF0F2942);
  static const navy2 = Color(0xFF1E4976);
  static const sky = Color(0xFF0284C7);
  static const cyan = Color(0xFF38BDF8);
  static const violet = Color(0xFF7C3AED);
  static const amber = Color(0xFFF59E0B);
  static const emerald = Color(0xFF10B981);
  static const rose = Color(0xFFE11D48);
  static const surface = Color(0xFFF1F5FA);
  static const border = Color(0xFFE2E8F0);
  static const muted = Color(0xFF64748B);

  static const darkGradient = LinearGradient(
    begin: AlignmentDirectional.topStart,
    end: AlignmentDirectional.bottomEnd,
    colors: [Color(0xFF0B2239), Color(0xFF0F2942), Color(0xFF082F49)],
  );

  static LinearGradient tile(Color c) => LinearGradient(
    begin: AlignmentDirectional.topStart,
    end: AlignmentDirectional.bottomEnd,
    colors: [Color.lerp(c, Colors.white, 0.15)!, Color.lerp(c, Colors.black, 0.15)!],
  );

  static const cardShadow = [BoxShadow(color: Color(0x0F0F2942), blurRadius: 18, offset: Offset(0, 6))];
}

class AppTheme {
  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.navy,
      primary: AppColors.navy,
      secondary: AppColors.sky,
      surface: Colors.white,
      error: AppColors.rose,
    );
    final base = ThemeData(useMaterial3: true, colorScheme: scheme, fontFamily: 'Cairo', scaffoldBackgroundColor: AppColors.surface);
    return base.copyWith(
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.navy,
        foregroundColor: Colors.white,
        elevation: 0,
        titleTextStyle: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800, fontSize: 17, color: Colors.white),
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 1.5,
        shadowColor: const Color(0x220F2942),
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Color(0xFFE6ECF3)),
        ),
      ),
      dividerTheme: const DividerThemeData(color: Color(0xFFE6ECF3), space: 1),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : null),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.sky : null),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? AppColors.sky.withValues(alpha: 0.14) : Colors.white,
          ),
          foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? AppColors.sky : AppColors.navy),
          textStyle: const WidgetStatePropertyAll(TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.navy,
          side: const BorderSide(color: Color(0xFFCBD5E1)),
          textStyle: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      dataTableTheme: const DataTableThemeData(
        headingTextStyle: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w800, fontSize: 12, color: AppColors.muted),
        dataTextStyle: TextStyle(fontFamily: 'Cairo', fontSize: 13, color: AppColors.navy),
        headingRowColor: WidgetStatePropertyAll(Color(0xFFF6F9FC)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFF8FAFC),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.sky, width: 1.6),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.navy,
          textStyle: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        labelStyle: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700, fontSize: 12, color: AppColors.navy),
      ),
    );
  }
}
