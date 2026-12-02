import 'package:flutter/material.dart';

/// 韶院盒子设计系统静态基础色与课程色板
class AppColors {
  AppColors._();

  static const Color canvas = Color(0xFFF6F7F9);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceMuted = Color(0xFFF0F2F6);
  static const Color border = Color(0xFFE6E9F0);

  static const Color textPrimary = Color(0xFF141824);
  static const Color textSecondary = Color(0xFF5C6475);
  static const Color textTertiary = Color(0xFF8C94A6);

  static const Color primary = Color(0xFF2563EB);
  static const Color primaryDark = Color(0xFF60A5FA);
  static const Color primarySoft = Color(0xFFEBF2FF);
  static const Color accent = Color(0xFF0D9488);
  static const Color accentSoft = Color(0xFFE6F7F5);
  static const Color purple = Color(0xFF7C3AED);
  static const Color purpleSoft = Color(0xFFF3EEFF);
  static const Color warning = Color(0xFFD97706);
  static const Color danger = Color(0xFFDC2626);

  /// 浅色模式课程色板
  static const List<Color> courseBgPalette = [
    Color(0xFFEBF2FF),
    Color(0xFFE6F7F5),
    Color(0xFFF3EEFF),
    Color(0xFFFFF4E5),
    Color(0xFFFCEEF3),
    Color(0xFFEEF7E8),
    Color(0xFFEAF4FB),
  ];

  static const List<Color> courseFgPalette = [
    Color(0xFF1D4ED8),
    Color(0xFF0F766E),
    Color(0xFF6D28D9),
    Color(0xFFB45309),
    Color(0xFFBE185D),
    Color(0xFF3F7D20),
    Color(0xFF0369A1),
  ];

  /// 深色模式课程色板（柔和低刺眼高可读）
  static const List<Color> courseDarkBgPalette = [
    Color(0xFF1B2B4B),
    Color(0xFF123434),
    Color(0xFF2B204A),
    Color(0xFF3C2B16),
    Color(0xFF3D1D2E),
    Color(0xFF1E3520),
    Color(0xFF163145),
  ];

  static const List<Color> courseDarkFgPalette = [
    Color(0xFF93C5FD),
    Color(0xFF5EEAD4),
    Color(0xFFC4B5FD),
    Color(0xFFFCD34D),
    Color(0xFFF9A8D4),
    Color(0xFFA7F3D0),
    Color(0xFF7DD3FC),
  ];
}

/// 亮/暗双模式自适应语义色板
@immutable
class AppSurfacePalette extends ThemeExtension<AppSurfacePalette> {
  const AppSurfacePalette({
    required this.canvas,
    required this.surface,
    required this.surfaceMuted,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.primary,
    required this.primarySoft,
    required this.glassFill,
    required this.glassBorder,
    required this.glassShadow,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceMuted;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color primary;
  final Color primarySoft;
  final Color glassFill;
  final Color glassBorder;
  final Color glassShadow;

  static const light = AppSurfacePalette(
    canvas: Color(0xFFF6F7F9),
    surface: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFF0F2F6),
    border: Color(0xFFE6E9F0),
    textPrimary: Color(0xFF141824),
    textSecondary: Color(0xFF5C6475),
    textTertiary: Color(0xFF8C94A6),
    primary: Color(0xFF2563EB),
    primarySoft: Color(0xFFEBF2FF),
    glassFill: Color(0xD9FFFFFF),
    glassBorder: Color(0xE6FFFFFF),
    glassShadow: Color(0x1A0F172A),
  );

  static const dark = AppSurfacePalette(
    canvas: Color(0xFF0B0F17),
    surface: Color(0xFF141A26),
    surfaceMuted: Color(0xFF1E2636),
    border: Color(0xFF252F42),
    textPrimary: Color(0xFFF1F5F9),
    textSecondary: Color(0xFF94A3B8),
    textTertiary: Color(0xFF64748B),
    primary: Color(0xFF60A5FA),
    primarySoft: Color(0xFF1B2B4B),
    glassFill: Color(0xCC161E2E),
    glassBorder: Color(0x2EFFFFFF),
    glassShadow: Color(0x55000000),
  );

  @override
  AppSurfacePalette copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceMuted,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? primary,
    Color? primarySoft,
    Color? glassFill,
    Color? glassBorder,
    Color? glassShadow,
  }) {
    return AppSurfacePalette(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceMuted: surfaceMuted ?? this.surfaceMuted,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      primary: primary ?? this.primary,
      primarySoft: primarySoft ?? this.primarySoft,
      glassFill: glassFill ?? this.glassFill,
      glassBorder: glassBorder ?? this.glassBorder,
      glassShadow: glassShadow ?? this.glassShadow,
    );
  }

  @override
  AppSurfacePalette lerp(ThemeExtension<AppSurfacePalette>? other, double t) {
    if (other is! AppSurfacePalette) return this;
    return AppSurfacePalette(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceMuted: Color.lerp(surfaceMuted, other.surfaceMuted, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      primarySoft: Color.lerp(primarySoft, other.primarySoft, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      glassShadow: Color.lerp(glassShadow, other.glassShadow, t)!,
    );
  }
}

extension AppThemeContextX on BuildContext {
  AppSurfacePalette get palette =>
      Theme.of(this).extension<AppSurfacePalette>() ?? AppSurfacePalette.light;

  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}

class AppTheme {
  AppTheme._();

  static ThemeData light() => _build(Brightness.light, AppSurfacePalette.light);

  static ThemeData dark() => _build(Brightness.dark, AppSurfacePalette.dark);

  static ThemeData _build(Brightness brightness, AppSurfacePalette p) {
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: p.canvas,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.primary,
        brightness: brightness,
        primary: p.primary,
        secondary: AppColors.accent,
        surface: p.surface,
      ),
      extensions: [p],
    );

    return base.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: p.canvas,
        foregroundColor: p.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: p.textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: p.border,
        thickness: 0.8,
      ),
      cardTheme: CardThemeData(
        color: p.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: p.border, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surfaceMuted,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.primary, width: 1.5),
        ),
      ),
    );
  }
}
