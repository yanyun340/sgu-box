import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/pdd_dynamic_code_provider.dart';
import '../data/tuxi_dynamic_code_provider.dart';
import '../domain/code_entry.dart';
import '../domain/dynamic_code_provider.dart';

class IdentityCodeState {
  const IdentityCodeState({
    required this.entries,
    required this.selectedIndex,
    required this.lastRefreshedAt,
    this.dynamicTokens = const {},
    this.dynamicLoading = const {},
    this.dynamicErrors = const {},
    this.pddConfigured = false,
    this.pddMaskedToken = '',
    this.pddMobileDesc = '',
    this.tuxiConfigured = false,
    this.tuxiMaskedUnionId = '',
  });

  final List<IdentityCodeEntry> entries;
  final int selectedIndex;
  final DateTime lastRefreshedAt;
  final Map<CodePlatform, DynamicCodeToken> dynamicTokens;
  final Map<CodePlatform, bool> dynamicLoading;
  final Map<CodePlatform, String> dynamicErrors;
  final bool pddConfigured;
  final String pddMaskedToken;
  final String pddMobileDesc;
  final bool tuxiConfigured;
  final String tuxiMaskedUnionId;

  IdentityCodeEntry get current =>
      entries[selectedIndex.clamp(0, entries.length - 1)];

  DynamicCodeToken? tokenFor(CodePlatform platform) => dynamicTokens[platform];

  bool isLoadingFor(CodePlatform platform) => dynamicLoading[platform] ?? false;

  String? errorFor(CodePlatform platform) {
    final err = dynamicErrors[platform];
    return (err == null || err.isEmpty) ? null : err;
  }

  bool isConfiguredFor(CodePlatform platform) {
    switch (platform) {
      case CodePlatform.pinduoduo:
        return pddConfigured;
      case CodePlatform.tuxi:
        return tuxiConfigured;
      case CodePlatform.cainiao:
        return true;
    }
  }

  /// 返回实际用于渲染的条目：仅使用实时动态令牌码值
  IdentityCodeEntry effectiveEntry(IdentityCodeEntry entry) {
    final token = dynamicTokens[entry.platform];
    if (isConfiguredFor(entry.platform) && token != null &&
        !token.isExpired() && token.codeValue.isNotEmpty) {
      return entry.copyWith(codeValue: token.codeValue);
    }
    return entry.copyWith(codeValue: '');
  }

  IdentityCodeState copyWith({
    List<IdentityCodeEntry>? entries,
    int? selectedIndex,
    DateTime? lastRefreshedAt,
    Map<CodePlatform, DynamicCodeToken>? dynamicTokens,
    Map<CodePlatform, bool>? dynamicLoading,
    Map<CodePlatform, String>? dynamicErrors,
    bool? pddConfigured,
    String? pddMaskedToken,
    String? pddMobileDesc,
    bool? tuxiConfigured,
    String? tuxiMaskedUnionId,
  }) {
    return IdentityCodeState(
      entries: entries ?? this.entries,
      selectedIndex: selectedIndex ?? this.selectedIndex,
      lastRefreshedAt: lastRefreshedAt ?? this.lastRefreshedAt,
      dynamicTokens: dynamicTokens ?? this.dynamicTokens,
      dynamicLoading: dynamicLoading ?? this.dynamicLoading,
      dynamicErrors: dynamicErrors ?? this.dynamicErrors,
      pddConfigured: pddConfigured ?? this.pddConfigured,
      pddMaskedToken: pddMaskedToken ?? this.pddMaskedToken,
      pddMobileDesc: pddMobileDesc ?? this.pddMobileDesc,
      tuxiConfigured: tuxiConfigured ?? this.tuxiConfigured,
      tuxiMaskedUnionId: tuxiMaskedUnionId ?? this.tuxiMaskedUnionId,
    );
  }
}

class IdentityCodeRefreshResult {
  const IdentityCodeRefreshResult({
    required this.ok,
    required this.codeChanged,
    this.message = '',
  });

  final bool ok;
  final bool codeChanged;
  final String message;
}

class IdentityCodeNotifier extends Notifier<IdentityCodeState> {
  static const _formatPrefsKey = 'sgu_box_identity_formats_v3';
  static const Duration _autoRetryBackoff = Duration(seconds: 60);

  final Map<CodePlatform, DateTime> _nextAutoRefreshAllowedAt = {};
  final Set<CodePlatform> _authExpiredBlocked = {};
  final Map<CodePlatform, int> _versions = {};

  int _version(CodePlatform platform) => _versions[platform] ?? 0;

  void _invalidateToken(CodePlatform platform) {
    _versions[platform] = _version(platform) + 1;
    _authExpiredBlocked.remove(platform);
    _nextAutoRefreshAllowedAt.remove(platform);
    state = state.copyWith(
      dynamicTokens: {...state.dynamicTokens}..remove(platform),
      dynamicLoading: {...state.dynamicLoading}..remove(platform),
      dynamicErrors: {...state.dynamicErrors}..remove(platform),
      pddMobileDesc: platform == CodePlatform.pinduoduo ? '' : null,
    );
  }
  bool _disposed = false;

  @override
  IdentityCodeState build() {
    _disposed = false;
    _nextAutoRefreshAllowedAt.clear();
    _authExpiredBlocked.clear();
    ref.onDispose(() => _disposed = true);
    _init();
    return IdentityCodeState(
      entries: IdentityCodeEntry.defaults(),
      selectedIndex: 0,
      lastRefreshedAt: DateTime.now(),
    );
  }

  /// 当前平台是否允许触发后台自动续期（避免凭证失效或断网时每秒轰炸接口）
  bool canAutoRefresh(CodePlatform platform, {DateTime? now}) {
    if (_authExpiredBlocked.contains(platform)) return false;
    final nextAt = _nextAutoRefreshAllowedAt[platform];
    if (nextAt != null && (now ?? DateTime.now()).isBefore(nextAt)) {
      return false;
    }
    return true;
  }

  Future<void> _init() async {
    await _loadFormatPrefs();
    await _loadDynamicStatus();
  }

  Future<void> _loadFormatPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_formatPrefsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = IdentityCodeEntry.decodeList(raw);
      final formatMap = {
        for (final item in decoded) item.platform: item.format,
      };
      final merged = IdentityCodeEntry.defaults()
          .map(
            (e) => e.copyWith(
              format: formatMap[e.platform] ?? e.format,
            ),
          )
          .toList();
      state = state.copyWith(entries: merged);
    } catch (_) {}
  }

  Future<void> _loadDynamicStatus() async {
    final pddVersion = _version(CodePlatform.pinduoduo);
    final tuxiVersion = _version(CodePlatform.tuxi);
    final pddProvider = ref.read(pddDynamicCodeProvider);
    final tuxiProvider = ref.read(tuxiDynamicCodeProvider);

    final pddCreds = await pddProvider.readCredentials();
    final tuxiCreds = await tuxiProvider.readCredentials();
    if (_disposed) return;

    if (pddVersion == _version(CodePlatform.pinduoduo)) {
      state = state.copyWith(
        pddConfigured: pddCreds.isValid,
        pddMaskedToken: pddCreds.isValid ? pddCreds.maskedToken : '',
      );
    }
    if (tuxiVersion == _version(CodePlatform.tuxi)) {
      state = state.copyWith(
        tuxiConfigured: tuxiCreds.isValid,
        tuxiMaskedUnionId: tuxiCreds.isValid ? tuxiCreds.maskedUnionId : '',
      );
    }

    if (pddCreds.isValid && pddVersion == _version(CodePlatform.pinduoduo)) {
      await refreshDynamicCode(CodePlatform.pinduoduo, isAuto: true);
    }
    if (!_disposed && tuxiCreds.isValid && tuxiVersion == _version(CodePlatform.tuxi)) {
      await refreshDynamicCode(CodePlatform.tuxi, isAuto: true);
    }
  }

  void selectIndex(int index) {
    final clamped = index.clamp(0, state.entries.length - 1);
    state = state.copyWith(selectedIndex: clamped);
    final platform = state.entries[clamped].platform;
    if ((platform == CodePlatform.pinduoduo && state.pddConfigured) ||
        (platform == CodePlatform.tuxi && state.tuxiConfigured)) {
      final existing = state.tokenFor(platform);
      if (existing == null || existing.shouldRefresh(leadSeconds: 15)) {
        refreshDynamicCode(platform, isAuto: true);
      }
    }
  }

  Future<void> toggleFormat(CodePlatform platform) async {
    final updated = state.entries.map((e) {
      if (e.platform != platform) return e;
      final nextFormat = e.format == CodeFormat.barcode128
          ? CodeFormat.qrCode
          : CodeFormat.barcode128;
      return e.copyWith(format: nextFormat);
    }).toList();
    state = state.copyWith(entries: updated);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _formatPrefsKey,
      IdentityCodeEntry.encodeList(updated),
    );
  }

  Future<IdentityCodeRefreshResult> markRefreshed() async {
    final platform = state.current.platform;
    if (platform == CodePlatform.pinduoduo && state.pddConfigured) {
      return refreshDynamicCode(CodePlatform.pinduoduo, force: true);
    }
    if (platform == CodePlatform.tuxi && state.tuxiConfigured) {
      return refreshDynamicCode(CodePlatform.tuxi, force: true);
    }
    state = state.copyWith(lastRefreshedAt: DateTime.now());
    return const IdentityCodeRefreshResult(ok: true, codeChanged: false);
  }

  Future<IdentityCodeRefreshResult> refreshDynamicCode(
    CodePlatform platform, {
    bool force = false,
    bool isAuto = false,
  }) async {
    if (platform == CodePlatform.cainiao) {
      return const IdentityCodeRefreshResult(ok: true, codeChanged: false);
    }
    if (state.isLoadingFor(platform)) {
      return const IdentityCodeRefreshResult(ok: false, codeChanged: false);
    }
    if (!force && !state.isConfiguredFor(platform)) {
      return const IdentityCodeRefreshResult(ok: false, codeChanged: false);
    }
    if (isAuto && !force && !canAutoRefresh(platform)) {
      return const IdentityCodeRefreshResult(ok: false, codeChanged: false);
    }

    final version = _version(platform);
    final previousCode = state.tokenFor(platform)?.codeValue ?? '';

    final nextLoading = Map<CodePlatform, bool>.from(state.dynamicLoading)
      ..[platform] = true;
    final nextErrors = Map<CodePlatform, String>.from(state.dynamicErrors)
      ..remove(platform);
    state = state.copyWith(
      dynamicLoading: nextLoading,
      dynamicErrors: nextErrors,
    );

    try {
      if (platform == CodePlatform.pinduoduo) {
        final pddProvider = ref.read(pddDynamicCodeProvider);
        final res = await pddProvider.fetchCodeWithMeta();
        if (_disposed || version != _version(platform)) {
          return const IdentityCodeRefreshResult(ok: false, codeChanged: false);
        }
        _authExpiredBlocked.remove(platform);
        _nextAutoRefreshAllowedAt.remove(platform);
        final changed =
            previousCode.isEmpty || previousCode != res.token.codeValue;
        final nextTokens =
            Map<CodePlatform, DynamicCodeToken>.from(state.dynamicTokens)
              ..[platform] = res.token;
        final doneLoading = Map<CodePlatform, bool>.from(state.dynamicLoading)
          ..[platform] = false;
        state = state.copyWith(
          dynamicTokens: nextTokens,
          dynamicLoading: doneLoading,
          pddMobileDesc: res.mobileInfoDesc.isNotEmpty
              ? res.mobileInfoDesc
              : state.pddMobileDesc,
          lastRefreshedAt: changed ? DateTime.now() : state.lastRefreshedAt,
        );
        return IdentityCodeRefreshResult(
          ok: true,
          codeChanged: changed,
          message: changed
              ? '拼多多身份码已更新'
              : '当前拼多多身份码仍在有效期内（到期将自动换新）',
        );
      } else if (platform == CodePlatform.tuxi) {
        final tuxiProvider = ref.read(tuxiDynamicCodeProvider);
        final token = await tuxiProvider.fetchToken(forceRefresh: force);
        if (_disposed || version != _version(platform)) {
          return const IdentityCodeRefreshResult(ok: false, codeChanged: false);
        }
        _authExpiredBlocked.remove(platform);
        _nextAutoRefreshAllowedAt.remove(platform);
        final changed = previousCode.isEmpty || previousCode != token.codeValue;
        final nextTokens =
            Map<CodePlatform, DynamicCodeToken>.from(state.dynamicTokens)
              ..[platform] = token;
        final doneLoading = Map<CodePlatform, bool>.from(state.dynamicLoading)
          ..[platform] = false;
        state = state.copyWith(
          dynamicTokens: nextTokens,
          dynamicLoading: doneLoading,
          lastRefreshedAt: changed ? DateTime.now() : state.lastRefreshedAt,
        );
        return IdentityCodeRefreshResult(
          ok: true,
          codeChanged: changed,
          message: changed ? '兔喜动态身份码已更新' : '当前兔喜身份码仍在有效期内',
        );
      }
      return const IdentityCodeRefreshResult(ok: true, codeChanged: false);
    } catch (e) {
      if (_disposed || version != _version(platform)) {
        return const IdentityCodeRefreshResult(ok: false, codeChanged: false);
      }
      if (e is PddCodeException && e.isAuthExpired) {
        _authExpiredBlocked.add(platform);
      } else {
        _nextAutoRefreshAllowedAt[platform] =
            DateTime.now().add(_autoRetryBackoff);
      }
      if (!_disposed) {
        final doneLoading = Map<CodePlatform, bool>.from(state.dynamicLoading)
          ..[platform] = false;
        final errMap = Map<CodePlatform, String>.from(state.dynamicErrors)
          ..[platform] = e.toString();
        state = state.copyWith(
          dynamicLoading: doneLoading,
          dynamicErrors: errMap,
        );
      }
      return IdentityCodeRefreshResult(
        ok: false,
        codeChanged: false,
        message: e.toString(),
      );
    }
  }

  /// 保存拼多多动态码凭证（支持粘贴整段 cURL 或纯 AccessToken）
  Future<({bool ok, String message})> savePddRawCredentials(
    String rawInput,
  ) async {
    final parsed = PddCredentials.parseFromRawInput(rawInput);
    if (!parsed.isValid) {
      return (
        ok: false,
        message: '未能识别到 accesstoken，请粘贴完整的 cURL 或纯 AccessToken',
      );
    }

    final pddProvider = ref.read(pddDynamicCodeProvider);
    await pddProvider.saveCredentials(parsed);
    if (_disposed) return (ok: false, message: '页面已关闭');
    _invalidateToken(CodePlatform.pinduoduo);
    state = state.copyWith(
      pddConfigured: true,
      pddMaskedToken: parsed.maskedToken,
    );

    await refreshDynamicCode(CodePlatform.pinduoduo, force: true);
    final err = state.errorFor(CodePlatform.pinduoduo);
    if (err != null) {
      return (ok: false, message: '凭证已保存，但拉取失败：$err');
    }
    return (ok: true, message: '已成功获取拼多多实时动态身份码');
  }

  Future<void> clearPddCredentials() async {
    final pddProvider = ref.read(pddDynamicCodeProvider);
    await pddProvider.clearCredentials();
    if (_disposed) return;
    _invalidateToken(CodePlatform.pinduoduo);
    state = state.copyWith(
      pddConfigured: false,
      pddMaskedToken: '',
      pddMobileDesc: '',
    );
  }

  /// 保存兔喜动态码凭证（支持粘贴 getSignCode cURL 或纯 unionId）
  Future<({bool ok, String message})> saveTuxiRawCredentials(
    String rawInput,
  ) async {
    final parsed = TuxiCredentials.parseFromRawInput(rawInput);
    if (!parsed.isValid) {
      return (
        ok: false,
        message: '未能识别到 unionId，请粘贴 Reqable 复制的 getSignCode 完整 cURL',
      );
    }

    final tuxiProvider = ref.read(tuxiDynamicCodeProvider);
    await tuxiProvider.saveCredentials(parsed);
    if (_disposed) return (ok: false, message: '页面已关闭');
    _invalidateToken(CodePlatform.tuxi);
    state = state.copyWith(
      tuxiConfigured: true,
      tuxiMaskedUnionId: parsed.maskedUnionId,
    );

    await refreshDynamicCode(CodePlatform.tuxi, force: true);
    final err = state.errorFor(CodePlatform.tuxi);
    if (err != null) {
      return (ok: false, message: '凭证已保存，但拉取失败：$err');
    }
    return (ok: true, message: '已成功获取兔喜实时动态身份码');
  }

  Future<void> clearTuxiCredentials() async {
    final tuxiProvider = ref.read(tuxiDynamicCodeProvider);
    await tuxiProvider.clearCredentials();
    if (_disposed) return;
    _invalidateToken(CodePlatform.tuxi);
    state = state.copyWith(
      tuxiConfigured: false,
      tuxiMaskedUnionId: '',
    );
  }
}

final identityCodeProvider =
    NotifierProvider<IdentityCodeNotifier, IdentityCodeState>(
  IdentityCodeNotifier.new,
);
