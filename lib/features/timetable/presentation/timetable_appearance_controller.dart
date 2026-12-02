import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TimetableAppearanceState {
  const TimetableAppearanceState({
    this.backgroundImagePath,
    this.cardOpacity = 0.86,
    this.backgroundBlur = 6.0,
  });

  final String? backgroundImagePath;
  final double cardOpacity;
  final double backgroundBlur;

  bool get hasBackground =>
      !kIsWeb &&
      backgroundImagePath != null &&
      backgroundImagePath!.isNotEmpty &&
      File(backgroundImagePath!).existsSync();

  TimetableAppearanceState copyWith({
    String? backgroundImagePath,
    bool clearBackground = false,
    double? cardOpacity,
    double? backgroundBlur,
  }) {
    return TimetableAppearanceState(
      backgroundImagePath:
          clearBackground ? null : (backgroundImagePath ?? this.backgroundImagePath),
      cardOpacity: cardOpacity ?? this.cardOpacity,
      backgroundBlur: backgroundBlur ?? this.backgroundBlur,
    );
  }
}

class TimetableAppearanceNotifier extends Notifier<TimetableAppearanceState> {
  static const _bgPathKey = 'sgu_box_timetable_bg_path_v1';
  static const _cardOpacityKey = 'sgu_box_timetable_card_opacity_v1';
  static const _bgBlurKey = 'sgu_box_timetable_bg_blur_v1';

  @override
  TimetableAppearanceState build() {
    _load();
    return const TimetableAppearanceState();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final path = prefs.getString(_bgPathKey);
    final opacity = prefs.getDouble(_cardOpacityKey) ?? 0.86;
    final blur = prefs.getDouble(_bgBlurKey) ?? 6.0;
    state = TimetableAppearanceState(
      backgroundImagePath: path,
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

    final docsDir = await getApplicationDocumentsDirectory();
    final destPath =
        '${docsDir.path}${Platform.pathSeparator}timetable_bg_${DateTime.now().millisecondsSinceEpoch}.jpg';
    await File(picked.path).copy(destPath);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_bgPathKey, destPath);
    state = state.copyWith(backgroundImagePath: destPath);
    return true;
  }

  Future<void> clearBackground() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_bgPathKey);
    state = state.copyWith(clearBackground: true);
  }

  Future<void> setCardOpacity(double value) async {
    final clamped = value.clamp(0.5, 1.0);
    state = state.copyWith(cardOpacity: clamped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_cardOpacityKey, clamped);
  }

  Future<void> setBackgroundBlur(double value) async {
    final clamped = value.clamp(0.0, 20.0);
    state = state.copyWith(backgroundBlur: clamped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_bgBlurKey, clamped);
  }
}

final timetableAppearanceProvider =
    NotifierProvider<TimetableAppearanceNotifier, TimetableAppearanceState>(
  TimetableAppearanceNotifier.new,
);
