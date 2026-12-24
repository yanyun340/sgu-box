import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 液态玻璃光学氛围风格（致敬 Obsidian Prism 经典预设体系）
enum PrismAtmosphere {
  /// 黑曜焦散 / 晶曜晴空（Obsidian Caustics × Daylight Crystal）
  obsidianCaustics,

  /// 液态云母（Liquid Mica 柔光折射球体）
  liquidMica,

  /// 暖玉宣纸 / 暖炭黑曜（Warm Alabaster × Warm Charcoal）
  warmAlabaster,
}

class ThemeModeNotifier extends StateNotifier<ThemeMode> {
  ThemeModeNotifier() : super(ThemeMode.system) {
    _load();
  }

  static const _storageKey = 'sgu_box_theme_mode_v1';

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    state = switch (raw) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    final raw = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    await prefs.setString(_storageKey, raw);
  }
}

final themeModeProvider =
    StateNotifierProvider<ThemeModeNotifier, ThemeMode>((ref) {
  return ThemeModeNotifier();
});

/// 全局「棱镜液态玻璃」质感开关（默认开启，可随时在工具箱一键切换回经典纯色模式）
class LiquidGlassNotifier extends StateNotifier<bool> {
  LiquidGlassNotifier() : super(true) {
    _load();
  }

  static const _storageKey = 'sgu_box_liquid_glass_v1';

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getBool(_storageKey);
    if (saved != null) {
      state = saved;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    if (state == enabled) return;
    state = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_storageKey, enabled);
  }
}

final liquidGlassProvider =
    StateNotifierProvider<LiquidGlassNotifier, bool>((ref) {
  return LiquidGlassNotifier();
});

/// 全局光学氛围预设（黑曜焦散 / 液态云母 / 暖玉宣纸）
class PrismAtmosphereNotifier extends StateNotifier<PrismAtmosphere> {
  PrismAtmosphereNotifier() : super(PrismAtmosphere.obsidianCaustics) {
    _load();
  }

  static const _storageKey = 'sgu_box_prism_atmosphere_v1';

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    state = switch (raw) {
      'liquid_mica' => PrismAtmosphere.liquidMica,
      'warm_alabaster' => PrismAtmosphere.warmAlabaster,
      _ => PrismAtmosphere.obsidianCaustics,
    };
  }

  Future<void> setAtmosphere(PrismAtmosphere mode) async {
    if (state == mode) return;
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    final raw = switch (mode) {
      PrismAtmosphere.obsidianCaustics => 'obsidian_caustics',
      PrismAtmosphere.liquidMica => 'liquid_mica',
      PrismAtmosphere.warmAlabaster => 'warm_alabaster',
    };
    await prefs.setString(_storageKey, raw);
  }
}

final prismAtmosphereProvider =
    StateNotifierProvider<PrismAtmosphereNotifier, PrismAtmosphere>((ref) {
  return PrismAtmosphereNotifier();
});
