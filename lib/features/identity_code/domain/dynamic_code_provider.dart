import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/pdd_dynamic_code_provider.dart';
import '../data/tuxi_dynamic_code_provider.dart';
import 'code_entry.dart';

/// 动态身份码令牌（预留给未来淘宝菜鸟 / 拼多多等动态刷新条码协议）
class DynamicCodeToken {
  const DynamicCodeToken({
    required this.codeValue,
    required this.expiresAt,
    required this.refreshIntervalSeconds,
    required this.providerId,
    this.issuedAt,
    this.serverTimeOffset = Duration.zero,
  });

  /// 当前动态条码 / 二维码载荷
  final String codeValue;

  /// 令牌过期时间（服务端时间基准）
  final DateTime expiresAt;

  /// 标准刷新周期（秒），例如 30 或 60
  final int refreshIntervalSeconds;

  /// 颁发该令牌的 Provider 标识
  final String providerId;

  /// 令牌签发时间（可选）
  final DateTime? issuedAt;

  /// 服务端与本机时间偏移量：`serverNow - localNow`
  final Duration serverTimeOffset;

  /// 计算本机校准后的服务端当前时间
  DateTime alignedNow({DateTime? localNow}) =>
      (localNow ?? DateTime.now()).add(serverTimeOffset);

  /// 距离过期的剩余时长（过期后恒为 Duration.zero）
  Duration remaining({DateTime? localNow}) {
    final diff = expiresAt.difference(alignedNow(localNow: localNow));
    return diff.isNegative ? Duration.zero : diff;
  }

  /// 距离过期的剩余秒数（向上取整，过期后为 0）
  int remainingSeconds({DateTime? localNow}) {
    final rem = remaining(localNow: localNow);
    if (rem <= Duration.zero) return 0;
    return (rem.inMilliseconds / 1000).ceil();
  }

  /// 令牌是否已过期
  bool isExpired({DateTime? localNow}) {
    return !expiresAt.isAfter(alignedNow(localNow: localNow));
  }

  /// 剩余有效时间占比（0.0 ~ 1.0），用于渲染倒计时进度条
  double remainingProgress({DateTime? localNow}) {
    if (refreshIntervalSeconds <= 0) return 0.0;
    final remMs = remaining(localNow: localNow).inMilliseconds;
    final totalMs = refreshIntervalSeconds * 1000;
    return (remMs / totalMs).clamp(0.0, 1.0);
  }

  /// 是否应触发提前刷新（默认在过期前 5 秒预刷新）
  bool shouldRefresh({DateTime? localNow, int leadSeconds = 5}) {
    return remainingSeconds(localNow: localNow) <= leadSeconds;
  }

  DynamicCodeToken copyWith({
    String? codeValue,
    DateTime? expiresAt,
    int? refreshIntervalSeconds,
    String? providerId,
    DateTime? issuedAt,
    Duration? serverTimeOffset,
  }) {
    return DynamicCodeToken(
      codeValue: codeValue ?? this.codeValue,
      expiresAt: expiresAt ?? this.expiresAt,
      refreshIntervalSeconds:
          refreshIntervalSeconds ?? this.refreshIntervalSeconds,
      providerId: providerId ?? this.providerId,
      issuedAt: issuedAt ?? this.issuedAt,
      serverTimeOffset: serverTimeOffset ?? this.serverTimeOffset,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'codeValue': codeValue,
      'expiresAt': expiresAt.toIso8601String(),
      'refreshIntervalSeconds': refreshIntervalSeconds,
      'providerId': providerId,
      'issuedAt': issuedAt?.toIso8601String(),
      'serverTimeOffsetMs': serverTimeOffset.inMilliseconds,
    };
  }

  factory DynamicCodeToken.fromMap(Map<String, dynamic> map) {
    return DynamicCodeToken(
      codeValue: map['codeValue'] as String? ?? '',
      expiresAt: DateTime.parse(map['expiresAt'] as String),
      refreshIntervalSeconds:
          (map['refreshIntervalSeconds'] as num?)?.toInt() ?? 60,
      providerId: map['providerId'] as String? ?? 'unknown',
      issuedAt: map['issuedAt'] != null
          ? DateTime.tryParse(map['issuedAt'] as String)
          : null,
      serverTimeOffset: Duration(
        milliseconds: (map['serverTimeOffsetMs'] as num?)?.toInt() ?? 0,
      ),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is DynamicCodeToken &&
        other.codeValue == codeValue &&
        other.expiresAt == expiresAt &&
        other.refreshIntervalSeconds == refreshIntervalSeconds &&
        other.providerId == providerId &&
        other.issuedAt == issuedAt &&
        other.serverTimeOffset == serverTimeOffset;
  }

  @override
  int get hashCode => Object.hash(
        codeValue,
        expiresAt,
        refreshIntervalSeconds,
        providerId,
        issuedAt,
        serverTimeOffset,
      );
}

/// 可插拔动态身份码提供者抽象接口
/// 后续接入菜鸟 / 拼多多等动态码协议时，只需实现本接口并注册到 [DynamicCodeRegistry]，
/// UI 层无需重写。
abstract class DynamicIdentityCodeProvider {
  /// 全局唯一提供者 ID（如 `cainiao_dynamic_v1`、`pdd_dynamic_v1`）
  String get providerId;

  /// 面向用户的展示名称
  String get displayName;

  /// 所属平台分类
  CodePlatform get platform;

  /// 条码 / 二维码制式
  CodeFormat get format;

  /// 默认刷新间隔（秒）
  int get defaultRefreshIntervalSeconds => 60;

  /// 当前提供者是否已完成凭证/授权配置
  Future<bool> isConfigured();

  /// 获取最新动态身份码令牌
  Future<DynamicCodeToken> fetchToken({
    Duration serverTimeOffset = Duration.zero,
  });
}

/// 静态身份码兜底适配器（将现有静态码平滑接入动态码抽象层）
class StaticFallbackCodeProvider implements DynamicIdentityCodeProvider {
  StaticFallbackCodeProvider({
    required this.entry,
    this.ttlSeconds = 86400,
  });

  final IdentityCodeEntry entry;
  final int ttlSeconds;

  @override
  String get providerId => 'static_${entry.platform.name}';

  @override
  String get displayName => entry.title;

  @override
  CodePlatform get platform => entry.platform;

  @override
  CodeFormat get format => entry.format;

  @override
  int get defaultRefreshIntervalSeconds => ttlSeconds;

  @override
  Future<bool> isConfigured() async => entry.hasValue;

  @override
  Future<DynamicCodeToken> fetchToken({
    Duration serverTimeOffset = Duration.zero,
  }) async {
    final now = DateTime.now().add(serverTimeOffset);
    return DynamicCodeToken(
      codeValue: entry.codeValue,
      expiresAt: now.add(Duration(seconds: ttlSeconds)),
      refreshIntervalSeconds: ttlSeconds,
      providerId: providerId,
      issuedAt: now,
      serverTimeOffset: serverTimeOffset,
    );
  }
}

/// 动态身份码提供者注册表
class DynamicCodeRegistry {
  DynamicCodeRegistry([Iterable<DynamicIdentityCodeProvider>? initial]) {
    if (initial != null) {
      for (final provider in initial) {
        register(provider);
      }
    }
  }

  final Map<String, DynamicIdentityCodeProvider> _providers = {};

  /// 计算服务端时间偏移量（`serverTime - localTime`），供倒计时校准使用
  static Duration computeServerTimeOffset({
    required DateTime serverTime,
    DateTime? localTime,
  }) {
    return serverTime.difference(localTime ?? DateTime.now());
  }

  /// 注册或覆盖一个动态码提供者
  void register(DynamicIdentityCodeProvider provider) {
    _providers[provider.providerId] = provider;
  }

  /// 注销指定提供者
  void unregister(String providerId) {
    _providers.remove(providerId);
  }

  /// 按 ID 查找提供者
  DynamicIdentityCodeProvider? byId(String providerId) =>
      _providers[providerId];

  /// 按平台查找第一个已注册的提供者
  DynamicIdentityCodeProvider? byPlatform(CodePlatform platform) {
    for (final provider in _providers.values) {
      if (provider.platform == platform) return provider;
    }
    return null;
  }

  /// 判断某平台是否已接入动态码提供者
  bool hasProviderFor(CodePlatform platform) => byPlatform(platform) != null;

  /// 所有已注册提供者的只读快照
  List<DynamicIdentityCodeProvider> get all =>
      List.unmodifiable(_providers.values);
}

/// 拼多多动态身份码 Provider 单例
final pddDynamicCodeProvider = Provider<PddDynamicCodeProvider>(
  (ref) => PddDynamicCodeProvider(),
);

/// 兔喜生活动态身份码 Provider 单例
final tuxiDynamicCodeProvider = Provider<TuxiDynamicCodeProvider>(
  (ref) => TuxiDynamicCodeProvider(),
);

/// 全局动态身份码注册表 Provider（默认已注册拼多多与兔喜动态码）
final dynamicCodeRegistryProvider = Provider<DynamicCodeRegistry>(
  (ref) => DynamicCodeRegistry([
    ref.watch(pddDynamicCodeProvider),
    ref.watch(tuxiDynamicCodeProvider),
  ]),
);
