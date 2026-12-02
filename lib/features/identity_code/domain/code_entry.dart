import 'dart:convert';
import 'package:flutter/material.dart';

enum CodePlatform {
  pinduoduo,
  cainiao,
  campus,
}

enum CodeFormat {
  barcode128,
  qrCode,
}

class IdentityCodeEntry {
  const IdentityCodeEntry({
    required this.platform,
    required this.title,
    required this.codeValue,
    required this.format,
    required this.dotColorValue,
    this.pickupNote = '',
  });

  final CodePlatform platform;
  final String title;
  final String codeValue;
  final CodeFormat format;
  final int dotColorValue;
  final String pickupNote;

  Color get dotColor => Color(dotColorValue);

  bool get hasValue => codeValue.trim().isNotEmpty;

  IdentityCodeEntry copyWith({
    String? title,
    String? codeValue,
    CodeFormat? format,
    String? pickupNote,
  }) {
    return IdentityCodeEntry(
      platform: platform,
      title: title ?? this.title,
      codeValue: codeValue ?? this.codeValue,
      format: format ?? this.format,
      dotColorValue: dotColorValue,
      pickupNote: pickupNote ?? this.pickupNote,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'platform': platform.name,
      'title': title,
      'codeValue': codeValue,
      'format': format.name,
      'dotColorValue': dotColorValue,
      'pickupNote': pickupNote,
    };
  }

  factory IdentityCodeEntry.fromMap(Map<String, dynamic> map) {
    final platform = CodePlatform.values.firstWhere(
      (e) => e.name == map['platform'],
      orElse: () => CodePlatform.pinduoduo,
    );
    return IdentityCodeEntry(
      platform: platform,
      title: map['title'] as String? ?? '身份码',
      codeValue: map['codeValue'] as String? ?? '',
      format: CodeFormat.values.firstWhere(
        (e) => e.name == map['format'],
        orElse: () => CodeFormat.barcode128,
      ),
      dotColorValue: (map['dotColorValue'] as num?)?.toInt() ?? 0xFFDC2626,
      pickupNote: map['pickupNote'] as String? ?? '',
    );
  }

  static List<IdentityCodeEntry> defaults() => const [
        IdentityCodeEntry(
          platform: CodePlatform.pinduoduo,
          title: '拼多多',
          codeValue: '',
          format: CodeFormat.barcode128,
          dotColorValue: 0xFFE11D48,
        ),
        IdentityCodeEntry(
          platform: CodePlatform.cainiao,
          title: '淘宝菜鸟',
          codeValue: '',
          format: CodeFormat.barcode128,
          dotColorValue: 0xFFF97316,
        ),
        IdentityCodeEntry(
          platform: CodePlatform.campus,
          title: '校园身份码',
          codeValue: '',
          format: CodeFormat.qrCode,
          dotColorValue: 0xFF2563EB,
        ),
      ];

  static String encodeList(List<IdentityCodeEntry> list) =>
      jsonEncode(list.map((e) => e.toMap()).toList());

  static List<IdentityCodeEntry> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(IdentityCodeEntry.fromMap)
        .toList();
  }
}
