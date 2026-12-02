import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/pdd_dynamic_code_provider.dart';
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

  IdentityCodeEntry get current =>
      entries[selectedIndex.clamp(0, entries.length - 1)];

  DynamicCodeToken? tokenFor(CodePlatform platform) => dynamicTokens[platform];

  bool isLoadingFor(CodePlatform platform) => dynamicLoading[platform] ?? false;

  String? errorFor(CodePlatform platform) {
    final err = dynamicErrors[platform];
    return (err == null || err.isEmpty) ? null : err;
  }

  /// 返回实际用于渲染的条目：若该平台已有动态令牌，则优先使用动态码值
  IdentityCodeEntry effectiveEntry(IdentityCodeEntry entry) {
    final token = dynamicTokens[entry.platform];
    if (token != null && token.codeValue.isNotEmpty) {
      return entry.copyWith(codeValue: token.codeValue);
    }
    return entry;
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
    );
  }
}

class IdentityCodeNotifier extends Notifier<IdentityCodeState> {
  static const _storageKey = 'sgu_box_identity_codes_v1';

  @override
  IdentityCodeState build() {
    _init();
    return IdentityCodeState(
      entries: IdentityCodeEntry.defaults(),
      selectedIndex: 0,
      lastRefreshedAt: DateTime.now(),
    );
  }

  Future<void> _init() async {
    await _loadStaticEntries();
    await _loadDynamicStatus();
  }

  Future<void> _loadStaticEntries() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = IdentityCodeEntry.decodeList(raw);
      if (decoded.isNotEmpty) {
        state = state.copyWith(entries: decoded);
      }
    } catch (_) {
      // 忽略损坏缓存，保持默认值
    }
  }

  Future<void> _loadDynamicStatus() async {
    final pddProvider = ref.read(pddDynamicCodeProvider);
    final creds = await pddProvider.readCredentials();
    state = state.copyWith(
      pddConfigured: creds.isValid,
      pddMaskedToken: creds.isValid ? creds.maskedToken : '',
    );
    if (creds.isValid) {
      await refreshDynamicCode(CodePlatform.pinduoduo);
    }
  }

  void selectIndex(int index) {
    final clamped = index.clamp(0, state.entries.length - 1);
    state = state.copyWith(selectedIndex: clamped);
    final selected = state.entries[clamped];
    if (selected.platform == CodePlatform.pinduoduo && state.pddConfigured) {
      final existing = state.tokenFor(CodePlatform.pinduoduo);
      if (existing == null || existing.shouldRefresh(leadSeconds: 15)) {
        refreshDynamicCode(CodePlatform.pinduoduo);
      }
    }
  }

  Future<void> markRefreshed() async {
    final platform = state.current.platform;
    if (platform == CodePlatform.pinduoduo && state.pddConfigured) {
      await refreshDynamicCode(CodePlatform.pinduoduo, force: true);
      return;
    }
    state = state.copyWith(lastRefreshedAt: DateTime.now());
  }

  Future<void> refreshDynamicCode(
    CodePlatform platform, {
    bool force = false,
  }) async {
    if (platform != CodePlatform.pinduoduo) return;
    if (state.isLoadingFor(platform)) return;
    if (!force && !state.pddConfigured) return;

    final nextLoading = Map<CodePlatform, bool>.from(state.dynamicLoading)
      ..[platform] = true;
    final nextErrors = Map<CodePlatform, String>.from(state.dynamicErrors)
      ..remove(platform);
    state = state.copyWith(
      dynamicLoading: nextLoading,
      dynamicErrors: nextErrors,
    );

    try {
      final pddProvider = ref.read(pddDynamicCodeProvider);
      final res = await pddProvider.fetchCodeWithMeta();
      final nextTokens =
          Map<CodePlatform, DynamicCodeToken>.from(state.dynamicTokens)
            ..[platform] = res.token;
      final doneLoading = Map<CodePlatform, bool>.from(state.dynamicLoading)
        ..[platform] = false;
      state = state.copyWith(
        dynamicTokens: nextTokens,
        dynamicLoading: doneLoading,
        pddMobileDesc:
            res.mobileInfoDesc.isNotEmpty ? res.mobileInfoDesc : state.pddMobileDesc,
        lastRefreshedAt: DateTime.now(),
      );
    } catch (e) {
      final doneLoading = Map<CodePlatform, bool>.from(state.dynamicLoading)
        ..[platform] = false;
      final errMap = Map<CodePlatform, String>.from(state.dynamicErrors)
        ..[platform] = e.toString();
      state = state.copyWith(
        dynamicLoading: doneLoading,
        dynamicErrors: errMap,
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
    state = state.copyWith(
      pddConfigured: true,
      pddMaskedToken: parsed.maskedToken,
    );

    await refreshDynamicCode(CodePlatform.pinduoduo, force: true);
    final err = state.errorFor(CodePlatform.pinduoduo);
    if (err != null) {
      return (ok: false, message: '凭证已保存，但拉取失败：$err');
    }
    return (
      ok: true,
      message: '已成功获取拼多多实时动态身份码',
    );
  }

  Future<void> clearPddCredentials() async {
    final pddProvider = ref.read(pddDynamicCodeProvider);
    await pddProvider.clearCredentials();
    final nextTokens =
        Map<CodePlatform, DynamicCodeToken>.from(state.dynamicTokens)
          ..remove(CodePlatform.pinduoduo);
    final nextErrors = Map<CodePlatform, String>.from(state.dynamicErrors)
      ..remove(CodePlatform.pinduoduo);
    state = state.copyWith(
      dynamicTokens: nextTokens,
      dynamicErrors: nextErrors,
      pddConfigured: false,
      pddMaskedToken: '',
      pddMobileDesc: '',
    );
  }

  Future<void> updateEntry(IdentityCodeEntry updatedEntry) async {
    final updated = state.entries
        .map((e) => e.platform == updatedEntry.platform ? updatedEntry : e)
        .toList();
    state = state.copyWith(entries: updated, lastRefreshedAt: DateTime.now());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, IdentityCodeEntry.encodeList(updated));
  }
}

final identityCodeProvider =
    NotifierProvider<IdentityCodeNotifier, IdentityCodeState>(
  IdentityCodeNotifier.new,
);
