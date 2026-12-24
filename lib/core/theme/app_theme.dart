import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../motion/app_page_transitions.dart';

/// 韶院盒子设计系统静态基础色与课程色板（对齐 Apple iOS 26 HIG 语义色系）
class AppColors {
  AppColors._();

  static const Color canvas = Color(0xFFF2F2F7);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceMuted = Color(0xFFE5E5EA);
  static const Color border = Color(0x1F3C3C43);

  static const Color textPrimary = Color(0xFF1C1C1E);
  static const Color textSecondary = Color(0xFF636366);
  static const Color textTertiary = Color(0xFF8E8E93);

  static const Color primary = Color(0xFF007AFF);
  static const Color primaryDark = Color(0xFF0A84FF);
  static const Color primarySoft = Color(0x1A007AFF);
  static const Color accent = Color(0xFF0D9488);
  static const Color accentSoft = Color(0xFFE6F7F5);
  static const Color purple = Color(0xFF7C3AED);
  static const Color purpleSoft = Color(0xFFF3EEFF);
  static const Color warning = Color(0xFFFF9500);
  static const Color danger = Color(0xFFFF3B30);

  /// 浅色模式课程色板（柔和清透，文字高对比）
  static const List<Color> courseBgPalette = [
    Color(0xFFEAF3FF),
    Color(0xFFE6F7F4),
    Color(0xFFF3EEFF),
    Color(0xFFFFF3E0),
    Color(0xFFFDECF2),
    Color(0xFFEDF7E8),
    Color(0xFFE8F5FC),
  ];

  static const List<Color> courseFgPalette = [
    Color(0xFF0055CC),
    Color(0xFF0F766E),
    Color(0xFF6D28D9),
    Color(0xFFB45309),
    Color(0xFFBE185D),
    Color(0xFF2E7D32),
    Color(0xFF0369A1),
  ];

  /// 深色模式课程色板（OLED 深底柔和色块 + 清晰亮色正文）
  static const List<Color> courseDarkBgPalette = [
    Color(0xFF162C4E),
    Color(0xFF123635),
    Color(0xFF2B204B),
    Color(0xFF3E2C14),
    Color(0xFF421C30),
    Color(0xFF1B3820),
    Color(0xFF143348),
  ];

  static const List<Color> courseDarkFgPalette = [
    Color(0xFF93C5FD),
    Color(0xFF5EEAD4),
    Color(0xFFD8B4FE),
    Color(0xFFFCD34D),
    Color(0xFFF9A8D4),
    Color(0xFF86EFAC),
    Color(0xFF7DD3FC),
  ];
}

/// 亮/暗双模式自适应语义色板（遵循 Apple iOS 26 HIG 纯净底板 + 晶透光学 Liquid Glass 层次）
@immutable
class AppSurfacePalette extends ThemeExtension<AppSurfacePalette> {
  const AppSurfacePalette({
    required this.canvas,
    required this.surface,
    required this.surfaceMuted,
    required this.surfaceElevated,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.primary,
    required this.primarySoft,
    required this.glassFill,
    required this.glassCardFill,
    required this.glassBorder,
    required this.glassHighlight,
    required this.glassShadow,
    required this.ambientTop,
    required this.ambientBottom,
    required this.ambientAccent,
    this.liquidGlassEnabled = true,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceMuted;
  final Color surfaceElevated;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color primary;
  final Color primarySoft;
  final Color glassFill;
  final Color glassCardFill;
  final Color glassBorder;
  final Color glassHighlight;
  final Color glassShadow;
  final Color ambientTop;
  final Color ambientBottom;
  final Color ambientAccent;
  final bool liquidGlassEnabled;

  /// iOS 26 浅色液态玻璃色板：纯净银瓷底色 + 高透光水晶浮层 + 锐利镜面高光棱边
  static const light = AppSurfacePalette(
    canvas: Color(0xFFF2F4F8),
    surface: Color(0xD4FFFFFF),
    surfaceMuted: Color(0x7AE4EAF4),
    surfaceElevated: Color(0xECFFFFFF),
    border: Color(0x1E0F172A),
    textPrimary: Color(0xFF111827),
    textSecondary: Color(0xFF555E6D),
    textTertiary: Color(0xFF8A93A2),
    primary: Color(0xFF007AFF),
    primarySoft: Color(0x1A007AFF),
    glassFill: Color(0x42FFFFFF),
    glassCardFill: Color(0xBDFFFFFF),
    glassBorder: Color(0xFCFFFFFF),
    glassHighlight: Color(0xFFFFFFFF),
    glassShadow: Color(0x180F172A),
    ambientTop: Color(0xFFECF1FA),
    ambientBottom: Color(0xFFF4F5F9),
    ambientAccent: Color(0xFF60A5FA),
    liquidGlassEnabled: true,
  );

  /// 经典纯色浅色色板（关闭液态玻璃时启用）
  static const classicLight = AppSurfacePalette(
    canvas: Color(0xFFF2F2F7),
    surface: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFE5E5EA),
    surfaceElevated: Color(0xFFFFFFFF),
    border: Color(0x1F3C3C43),
    textPrimary: Color(0xFF1C1C1E),
    textSecondary: Color(0xFF636366),
    textTertiary: Color(0xFF8E8E93),
    primary: Color(0xFF007AFF),
    primarySoft: Color(0x18007AFF),
    glassFill: Color(0xEBFFFFFF),
    glassCardFill: Color(0xFFFFFFFF),
    glassBorder: Color(0x1F3C3C43),
    glassHighlight: Color(0xFFFFFFFF),
    glassShadow: Color(0x14000000),
    ambientTop: Color(0xFFF2F2F7),
    ambientBottom: Color(0xFFF2F2F7),
    ambientAccent: Color(0xFF007AFF),
    liquidGlassEnabled: false,
  );

  /// iOS 26 深色液态玻璃色板：纯正 OLED 碳黑底 + 熏黑水晶透镜 + 银白刀锋高光边
  static const dark = AppSurfacePalette(
    canvas: Color(0xFF000000),
    surface: Color(0xB8181C25),
    surfaceMuted: Color(0x21FFFFFF),
    surfaceElevated: Color(0x36FFFFFF),
    border: Color(0x2EFFFFFF),
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFB5BDC9),
    textTertiary: Color(0xFF848D9C),
    primary: Color(0xFF0A84FF),
    primarySoft: Color(0x290A84FF),
    glassFill: Color(0x47121722),
    glassCardFill: Color(0xA6161B26),
    glassBorder: Color(0x6BFFFFFF),
    glassHighlight: Color(0xFFFFFFFF),
    glassShadow: Color(0xCC000000),
    ambientTop: Color(0xFF050811),
    ambientBottom: Color(0xFF000000),
    ambientAccent: Color(0xFF3B82F6),
    liquidGlassEnabled: true,
  );

  /// 经典纯黑 OLED 深色色板（关闭液态玻璃时启用）
  static const classicDark = AppSurfacePalette(
    canvas: Color(0xFF000000),
    surface: Color(0xFF1C1C1E),
    surfaceMuted: Color(0xFF2C2C2E),
    surfaceElevated: Color(0xFF3A3A3C),
    border: Color(0x3D545458),
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFAEAEB2),
    textTertiary: Color(0xFF8E8E93),
    primary: Color(0xFF0A84FF),
    primarySoft: Color(0x260A84FF),
    glassFill: Color(0xE01C1C1E),
    glassCardFill: Color(0xFF1C1C1E),
    glassBorder: Color(0x3D545458),
    glassHighlight: Color(0x24FFFFFF),
    glassShadow: Color(0x99000000),
    ambientTop: Color(0xFF000000),
    ambientBottom: Color(0xFF000000),
    ambientAccent: Color(0xFF0A84FF),
    liquidGlassEnabled: false,
  );

  @override
  AppSurfacePalette copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceMuted,
    Color? surfaceElevated,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? primary,
    Color? primarySoft,
    Color? glassFill,
    Color? glassCardFill,
    Color? glassBorder,
    Color? glassHighlight,
    Color? glassShadow,
    Color? ambientTop,
    Color? ambientBottom,
    Color? ambientAccent,
    bool? liquidGlassEnabled,
  }) {
    return AppSurfacePalette(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceMuted: surfaceMuted ?? this.surfaceMuted,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      primary: primary ?? this.primary,
      primarySoft: primarySoft ?? this.primarySoft,
      glassFill: glassFill ?? this.glassFill,
      glassCardFill: glassCardFill ?? this.glassCardFill,
      glassBorder: glassBorder ?? this.glassBorder,
      glassHighlight: glassHighlight ?? this.glassHighlight,
      glassShadow: glassShadow ?? this.glassShadow,
      ambientTop: ambientTop ?? this.ambientTop,
      ambientBottom: ambientBottom ?? this.ambientBottom,
      ambientAccent: ambientAccent ?? this.ambientAccent,
      liquidGlassEnabled: liquidGlassEnabled ?? this.liquidGlassEnabled,
    );
  }

  @override
  AppSurfacePalette lerp(ThemeExtension<AppSurfacePalette>? other, double t) {
    if (other is! AppSurfacePalette) return this;
    return AppSurfacePalette(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceMuted: Color.lerp(surfaceMuted, other.surfaceMuted, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      primarySoft: Color.lerp(primarySoft, other.primarySoft, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      glassCardFill: Color.lerp(glassCardFill, other.glassCardFill, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      glassHighlight: Color.lerp(glassHighlight, other.glassHighlight, t)!,
      glassShadow: Color.lerp(glassShadow, other.glassShadow, t)!,
      ambientTop: Color.lerp(ambientTop, other.ambientTop, t)!,
      ambientBottom: Color.lerp(ambientBottom, other.ambientBottom, t)!,
      ambientAccent: Color.lerp(ambientAccent, other.ambientAccent, t)!,
      liquidGlassEnabled:
          t < 0.5 ? liquidGlassEnabled : other.liquidGlassEnabled,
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

  static ThemeData light({
    bool liquidGlass = true,
    bool hasAmbientBackdrop = false,
  }) =>
      _build(
        Brightness.light,
        liquidGlass ? AppSurfacePalette.light : AppSurfacePalette.classicLight,
        hasAmbientBackdrop: hasAmbientBackdrop && liquidGlass,
      );

  static ThemeData dark({
    bool liquidGlass = true,
    bool hasAmbientBackdrop = false,
  }) =>
      _build(
        Brightness.dark,
        liquidGlass ? AppSurfacePalette.dark : AppSurfacePalette.classicDark,
        hasAmbientBackdrop: hasAmbientBackdrop && liquidGlass,
      );

  static ThemeData _build(
    Brightness brightness,
    AppSurfacePalette p, {
    required bool hasAmbientBackdrop,
  }) {
    final isDark = brightness == Brightness.dark;
    final glass = p.liquidGlassEnabled;
    final scaffoldBg = hasAmbientBackdrop ? Colors.transparent : p.canvas;
    final appBarBg = hasAmbientBackdrop ? Colors.transparent : p.canvas;
    final dialogGlassBg = glass
        ? (isDark ? const Color(0xD4141822) : const Color(0xE6FFFFFF))
        : p.surface;

    final colorScheme = ColorScheme.fromSeed(
      seedColor: p.primary,
      brightness: brightness,
      primary: p.primary,
      onPrimary: Colors.white,
      secondary: AppColors.accent,
      surface: p.surface,
    ).copyWith(
      primary: p.primary,
      onPrimary: Colors.white,
      secondaryContainer: p.surfaceMuted,
      onSecondaryContainer: p.textPrimary,
      surface: p.surface,
      onSurface: p.textPrimary,
      outline: p.border,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: scaffoldBg,
      colorScheme: colorScheme,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: brightness,
        primaryColor: p.primary,
        scaffoldBackgroundColor: scaffoldBg,
        barBackgroundColor: p.glassFill,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.iOS: AppParallaxPageTransitionsBuilder(),
          TargetPlatform.macOS: AppParallaxPageTransitionsBuilder(),
          TargetPlatform.android: AppParallaxPageTransitionsBuilder(),
          TargetPlatform.windows: AppParallaxPageTransitionsBuilder(),
          TargetPlatform.linux: AppParallaxPageTransitionsBuilder(),
        },
      ),
      extensions: [p],
    );

    return base.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: appBarBg,
        foregroundColor: p.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: p.textPrimary,
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.45,
        ),
        iconTheme: IconThemeData(color: p.primary, size: 22),
      ),
      dividerTheme: DividerThemeData(
        color: p.border,
        thickness: 0.5,
        space: 0.5,
      ),
      cardTheme: CardThemeData(
        color: glass ? p.glassCardFill : p.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: glass
              ? BorderSide(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.90),
                  width: 0.9,
                )
              : (isDark
                  ? BorderSide(color: p.border, width: 0.5)
                  : BorderSide.none),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: dialogGlassBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: glass
              ? BorderSide(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.22)
                      : Colors.white.withValues(alpha: 0.92),
                  width: 1.0,
                )
              : (isDark
                  ? BorderSide(color: p.border, width: 0.5)
                  : BorderSide.none),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: dialogGlassBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: glass
              ? p.primary.withValues(alpha: isDark ? 0.92 : 0.94)
              : p.primary,
          foregroundColor: Colors.white,
          disabledBackgroundColor: p.surfaceMuted,
          disabledForegroundColor: p.textTertiary,
          minimumSize: const Size(44, 46),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          elevation: 0,
          side: glass
              ? BorderSide(
                  color: Colors.white.withValues(alpha: isDark ? 0.28 : 0.52),
                  width: 0.85,
                )
              : BorderSide.none,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.primary,
          backgroundColor: glass
              ? (isDark
                  ? Colors.white.withValues(alpha: 0.09)
                  : Colors.white.withValues(alpha: 0.72))
              : null,
          minimumSize: const Size(44, 46),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          side: BorderSide(
            color: glass
                ? (isDark
                    ? Colors.white.withValues(alpha: 0.20)
                    : Colors.black.withValues(alpha: 0.08))
                : p.border,
            width: 0.9,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.primary,
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(44, 44),
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: glass
            ? (isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.white.withValues(alpha: 0.76))
            : (isDark ? p.surfaceMuted : const Color(0xFFF2F2F7)),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: glass
              ? BorderSide(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.black.withValues(alpha: 0.07),
                  width: 0.8,
                )
              : BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: glass
              ? BorderSide(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.black.withValues(alpha: 0.07),
                  width: 0.8,
                )
              : BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: p.primary, width: 1.5),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: dialogGlassBg,
        surfaceTintColor: Colors.transparent,
        elevation: isDark ? 12 : 10,
        shadowColor: p.glassShadow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.92),
            width: 0.9,
          ),
        ),
        position: PopupMenuPosition.under,
        textStyle: TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w500,
          color: p.textPrimary,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: glass
            ? (isDark ? const Color(0xE0181D29) : const Color(0xE0161B26))
            : (isDark ? const Color(0xFF2C2C2E) : const Color(0xFF1C1C1E)),
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: glass
              ? BorderSide(
                  color: Colors.white.withValues(alpha: 0.24),
                  width: 0.9,
                )
              : BorderSide.none,
        ),
      ),
    );
  }
}
