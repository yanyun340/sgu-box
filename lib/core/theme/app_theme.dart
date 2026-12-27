import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../motion/app_page_transitions.dart';
import 'theme_controller.dart';

/// 韶院盒子设计系统静态基础色与课程色板（融合 Apple HIG 与 Obsidian Prism 光学色系）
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

  /// 深色模式课程色板（黑曜深底柔和色块 + 清晰亮色正文）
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

/// 亮/暗双模式自适应语义色板（对标 Obsidian Prism 经典四套光学调色盘 + 经典纯色回退）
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
    this.atmosphere = PrismAtmosphere.obsidianCaustics,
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
  final PrismAtmosphere atmosphere;

  bool get isWarm => atmosphere == PrismAtmosphere.warmAlabaster;

  /// iOS Liquid Glass · Daylight Crystal（浅色：沉静冷灰画布 + 温润陶瓷内容卡 + 高透悬浮玻璃层）
  static const light = AppSurfacePalette(
    canvas: Color(0xFFEEF2F7),
    surface: Color(0xEAFFFFFF),
    surfaceMuted: Color(0x9CE5ECF6),
    surfaceElevated: Color(0xF5FFFFFF),
    border: Color(0x160F172A),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF334155),
    textTertiary: Color(0xFF5B6B82),
    primary: Color(0xFF2563EB),
    primarySoft: Color(0x1C2563EB),
    glassFill: Color(0xB3FFFFFF),
    glassCardFill: Color(0xE8FFFFFF),
    glassBorder: Color(0xF0FFFFFF),
    glassHighlight: Color(0xFFFFFFFF),
    glassShadow: Color(0x160F172A),
    ambientTop: Color(0xFFE6ECF5),
    ambientBottom: Color(0xFFEEF2F7),
    ambientAccent: Color(0xFF4285F4),
    liquidGlassEnabled: true,
    atmosphere: PrismAtmosphere.obsidianCaustics,
  );

  /// iOS Liquid Glass · Warm Alabaster（浅色暖玉：宣纸底 + 温润玉白内容卡 + 高透悬浮玻璃层）
  static const warmLight = AppSurfacePalette(
    canvas: Color(0xFFF2EFE8),
    surface: Color(0xEBFFFDF9),
    surfaceMuted: Color(0x9CECE7DC),
    surfaceElevated: Color(0xF5FFFDF9),
    border: Color(0x172A2014),
    textPrimary: Color(0xFF1C1814),
    textSecondary: Color(0xFF3F3830),
    textTertiary: Color(0xFF645B50),
    primary: Color(0xFFC25934),
    primarySoft: Color(0x1CC25934),
    glassFill: Color(0xB8FFFDF9),
    glassCardFill: Color(0xEBFFFDF9),
    glassBorder: Color(0xF0FFFDF9),
    glassHighlight: Color(0xFFFFFDF9),
    glassShadow: Color(0x16382918),
    ambientTop: Color(0xFFE9E3D7),
    ambientBottom: Color(0xFFF2EFE8),
    ambientAccent: Color(0xFFD97757),
    liquidGlassEnabled: true,
    atmosphere: PrismAtmosphere.warmAlabaster,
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

  /// iOS Liquid Glass · Obsidian Dark（深色：深曜石底 + 细腻哑光石墨内容卡 + 通透悬浮水晶层）
  static const dark = AppSurfacePalette(
    canvas: Color(0xFF0B0C10),
    surface: Color(0xD9161822),
    surfaceMuted: Color(0x1EFFFFFF),
    surfaceElevated: Color(0x30FFFFFF),
    border: Color(0x18DAE4FF),
    textPrimary: Color(0xFFF2F2F5),
    textSecondary: Color(0xFFC4C4CE),
    textTertiary: Color(0xFF8A8A98),
    primary: Color(0xFF3B82F6),
    primarySoft: Color(0x283B82F6),
    glassFill: Color(0xA612141E),
    glassCardFill: Color(0xD9161822),
    glassBorder: Color(0x2ADAE4FF),
    glassHighlight: Color(0x24FFFFFF),
    glassShadow: Color(0x8A000000),
    ambientTop: Color(0xFF090A0E),
    ambientBottom: Color(0xFF0E1016),
    ambientAccent: Color(0xFF4285F4),
    liquidGlassEnabled: true,
    atmosphere: PrismAtmosphere.obsidianCaustics,
  );

  /// iOS Liquid Glass · Warm Charcoal（深色暖炭：哑光炭灰内容卡 + 通透暖水晶悬浮层）
  static const warmDark = AppSurfacePalette(
    canvas: Color(0xFF131210),
    surface: Color(0xDC1C1B19),
    surfaceMuted: Color(0x1EF5F0E6),
    surfaceElevated: Color(0x30F5F0E6),
    border: Color(0x18F5F0E6),
    textPrimary: Color(0xFFF2EFE9),
    textSecondary: Color(0xFFCEC8BC),
    textTertiary: Color(0xFFA39E93),
    primary: Color(0xFFD97757),
    primarySoft: Color(0x2AD97757),
    glassFill: Color(0xAA191816),
    glassCardFill: Color(0xDC1C1B19),
    glassBorder: Color(0x2AF5EBDC),
    glassHighlight: Color(0x22FFF8EC),
    glassShadow: Color(0x8F000000),
    ambientTop: Color(0xFF100F0D),
    ambientBottom: Color(0xFF151412),
    ambientAccent: Color(0xFFD97757),
    liquidGlassEnabled: true,
    atmosphere: PrismAtmosphere.warmAlabaster,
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
    PrismAtmosphere? atmosphere,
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
      atmosphere: atmosphere ?? this.atmosphere,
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
      atmosphere: t < 0.5 ? atmosphere : other.atmosphere,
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

  /// 全局状态栏与系统导航栏前景图标自适应样式：
  /// 浅色模式固定深色图标 + 透明底，深色模式固定浅色图标 + 透明底。
  static SystemUiOverlayStyle overlayStyleFor(bool isDark) {
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness:
          isDark ? Brightness.light : Brightness.dark,
    );
  }

  static ThemeData light({
    bool liquidGlass = true,
    bool hasAmbientBackdrop = false,
    PrismAtmosphere atmosphere = PrismAtmosphere.obsidianCaustics,
  }) {
    final palette = !liquidGlass
        ? AppSurfacePalette.classicLight
        : (atmosphere == PrismAtmosphere.warmAlabaster
            ? AppSurfacePalette.warmLight
            : AppSurfacePalette.light.copyWith(atmosphere: atmosphere));
    return _build(
      Brightness.light,
      palette,
      hasAmbientBackdrop: hasAmbientBackdrop && liquidGlass,
    );
  }

  static ThemeData dark({
    bool liquidGlass = true,
    bool hasAmbientBackdrop = false,
    PrismAtmosphere atmosphere = PrismAtmosphere.obsidianCaustics,
  }) {
    final palette = !liquidGlass
        ? AppSurfacePalette.classicDark
        : (atmosphere == PrismAtmosphere.warmAlabaster
            ? AppSurfacePalette.warmDark
            : AppSurfacePalette.dark.copyWith(atmosphere: atmosphere));
    return _build(
      Brightness.dark,
      palette,
      hasAmbientBackdrop: hasAmbientBackdrop && liquidGlass,
    );
  }

  static ThemeData _build(
    Brightness brightness,
    AppSurfacePalette p, {
    required bool hasAmbientBackdrop,
  }) {
    final isDark = brightness == Brightness.dark;
    final glass = p.liquidGlassEnabled;
    final overlayStyle = overlayStyleFor(isDark);
    final scaffoldBg = hasAmbientBackdrop ? Colors.transparent : p.canvas;
    final appBarBg = hasAmbientBackdrop ? Colors.transparent : p.canvas;
    final dialogGlassBg = glass
        ? (isDark
            ? (p.isWarm ? const Color(0xE81A1917) : const Color(0xE8131419))
            : (p.isWarm ? const Color(0xF2FFFDF9) : const Color(0xF2FFFFFF)))
        : p.surface;
    // 深色模式主按钮填充采用高饱和钴蓝/深陶红，确保纯白字对比度 ≥ 5.1:1（满足 WCAG AA）
    final filledButtonBg = isDark
        ? (p.isWarm
            ? const Color(0xFFB84B28)
            : (glass ? const Color(0xFF2563EB) : const Color(0xFF1D63ED)))
        : p.primary;
    final pressOverlayColor = isDark
        ? Colors.white.withValues(alpha: 0.09)
        : Colors.black.withValues(alpha: 0.06);
    final filledOverlayColor =
        Colors.black.withValues(alpha: isDark ? 0.22 : 0.14);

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
      highlightColor: pressOverlayColor,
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
        systemOverlayStyle: overlayStyle,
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
          borderRadius: BorderRadius.circular(20),
          side: glass
              ? BorderSide(color: p.border, width: 0.8)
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
          borderRadius: BorderRadius.circular(26),
          side: glass
              ? BorderSide(color: p.glassBorder, width: 0.9)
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
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: filledButtonBg,
          foregroundColor: Colors.white,
          disabledBackgroundColor: p.surfaceMuted,
          disabledForegroundColor: p.textTertiary,
          minimumSize: const Size(44, 46),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
          ),
        ).copyWith(
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) return filledOverlayColor;
            return Colors.transparent;
          }),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.primary,
          backgroundColor: glass
              ? (isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : Colors.white.withValues(alpha: 0.72))
              : null,
          minimumSize: const Size(44, 46),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          side: BorderSide(color: p.border, width: 0.9),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
          ),
        ).copyWith(
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) return pressOverlayColor;
            return Colors.transparent;
          }),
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
        ).copyWith(
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) return pressOverlayColor;
            return Colors.transparent;
          }),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(44, 44),
          tapTargetSize: MaterialTapTargetSize.padded,
        ).copyWith(
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) return pressOverlayColor;
            return Colors.transparent;
          }),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: glass
            ? (isDark
                ? Colors.white.withValues(alpha: 0.07)
                : Colors.white.withValues(alpha: 0.76))
            : (isDark ? p.surfaceMuted : const Color(0xFFF2F2F7)),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: BorderSide(color: p.primary, width: 1.5),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: dialogGlassBg,
        surfaceTintColor: Colors.transparent,
        elevation: isDark ? 12 : 8,
        shadowColor: p.glassShadow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: p.glassBorder, width: 0.85),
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
            ? (isDark ? const Color(0xEB15171F) : const Color(0xEB131826))
            : (isDark ? const Color(0xFF2C2C2E) : const Color(0xFF1C1C1E)),
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: glass
              ? BorderSide(
                  color: Colors.white.withValues(alpha: 0.14),
                  width: 0.75,
                )
              : BorderSide.none,
        ),
      ),
    );
  }
}
