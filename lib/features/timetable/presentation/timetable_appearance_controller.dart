import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TimetableAppearanceState {
  const TimetableAppearanceState({
    this.backgroundImagePath,
    this.backgroundExists = false,
    this.cardOpacity = 0.86,
    this.backgroundBlur = 6.0,
  });

  final String? backgroundImagePath;
  final bool backgroundExists;
  final double cardOpacity;
  final double backgroundBlur;

  /// 纯内存状态读取，避免在 `build()` 期触发同步磁盘 `File.existsSync()`
  bool get hasBackground =>
      !kIsWeb &&
      backgroundExists &&
      backgroundImagePath != null &&
      backgroundImagePath!.isNotEmpty;

  TimetableAppearanceState copyWith({
    String? backgroundImagePath,
    bool? backgroundExists,
    bool clearBackground = false,
    double? cardOpacity,
    double? backgroundBlur,
  }) {
    return TimetableAppearanceState(
      backgroundImagePath: clearBackground
          ? null
          : (backgroundImagePath ?? this.backgroundImagePath),
      backgroundExists: clearBackground
          ? false
          : (backgroundExists ?? this.backgroundExists),
      cardOpacity: cardOpacity ?? this.cardOpacity,
      backgroundBlur: backgroundBlur ?? this.backgroundBlur,
    );
  }
}

class TimetableAppearanceNotifier extends Notifier<TimetableAppearanceState> {
  static const _bgPathKey = 'sgu_box_timetable_bg_path_v1';
  static const _cardOpacityKey = 'sgu_box_timetable_card_opacity_v1';
  static const _bgBlurKey = 'sgu_box_timetable_bg_blur_v1';

  int _mutationSeq = 0;

  @override
  TimetableAppearanceState build() {
    _load();
    return const TimetableAppearanceState();
  }

  Future<void> _load() async {
    final loadSeq = _mutationSeq;
    final prefs = await SharedPreferences.getInstance();
    final path = prefs.getString(_bgPathKey);
    final opacity = prefs.getDouble(_cardOpacityKey) ?? 0.86;
    final blur = prefs.getDouble(_bgBlurKey) ?? 6.0;

    var exists = false;
    if (!kIsWeb && path != null && path.isNotEmpty) {
      try {
        exists = await File(path).exists();
      } catch (_) {
        exists = false;
      }
    }

    if (loadSeq != _mutationSeq) return;
    state = TimetableAppearanceState(
      backgroundImagePath: exists ? path : null,
      backgroundExists: exists,
      cardOpacity: opacity.clamp(0.5, 1.0),
      backgroundBlur: blur.clamp(0.0, 20.0),
    );
  }

  Future<bool> pickBackgroundImage() async {
    if (kIsWeb) return false;
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      imageQuality: 88,
    );
    if (picked == null) return false;

    final oldPath = state.backgroundImagePath;
    final docsDir = await getApplicationDocumentsDirectory();
    final destPath =
        '${docsDir.path}${Platform.pathSeparator}timetable_bg_${DateTime.now().millisecondsSinceEpoch}.jpg';
    await File(picked.path).copy(destPath);

    _mutationSeq++;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_bgPathKey, destPath);
    state = state.copyWith(
      backgroundImagePath: destPath,
      backgroundExists: true,
    );

    if (oldPath != null && oldPath.isNotEmpty && oldPath != destPath) {
      _deleteFileSilently(oldPath);
    }
    return true;
  }

  Future<void> clearBackground() async {
    final oldPath = state.backgroundImagePath;
    _mutationSeq++;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_bgPathKey);
    state = state.copyWith(clearBackground: true);
    if (oldPath != null && oldPath.isNotEmpty) {
      _deleteFileSilently(oldPath);
    }
  }

  Future<void> setCardOpacity(double value) async {
    _mutationSeq++;
    final clamped = value.clamp(0.5, 1.0);
    state = state.copyWith(cardOpacity: clamped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_cardOpacityKey, clamped);
  }

  Future<void> setBackgroundBlur(double value) async {
    _mutationSeq++;
    final clamped = value.clamp(0.0, 20.0);
    state = state.copyWith(backgroundBlur: clamped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_bgBlurKey, clamped);
  }

  Future<void> _deleteFileSilently(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // 旧壁纸删除失败不影响主流程
    }
  }
}

final timetableAppearanceProvider =
    NotifierProvider<TimetableAppearanceNotifier, TimetableAppearanceState>(
  TimetableAppearanceNotifier.new,
);
