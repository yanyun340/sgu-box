import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

/// 实时在线小白车数据模型（来自青程出行 MQTT GPS 推送）
@immutable
class LiveShuttleBus {
  const LiveShuttleBus({
    required this.busId,
    required this.busCode,
    required this.location,
    required this.directionDeg,
    required this.timestampMs,
    required this.receivedAt,
    required this.fromRetained,
  });

  final String busId;
  final String busCode;
  final LatLng location;

  /// 车头朝向（度，已归一化到 [0, 360)，0 = 正北，顺时针）
  final double directionDeg;

  /// 车端上报时间戳（毫秒）
  final int timestampMs;

  /// 本机收到该条定位的时间
  final DateTime receivedAt;

  /// 是否来自 Broker 首次连接推送的留存历史消息
  final bool fromRetained;

  /// 判定该车辆在 [now] 时刻是否仍处于在线运行状态
  ///
  /// - 非 retain 实时推送：只要本机在 [liveTimeout] 内收到过更新即视为活跃；
  /// - retain 留存消息：必须车端 [timestampMs] 与 [now] 差距在 [retainedMaxAge] 内，
  ///   防止把数天/数月前已停运的车辆显示在地图上。
  bool isActiveAt(
    DateTime now, {
    Duration liveTimeout = const Duration(minutes: 3),
    Duration retainedMaxAge = const Duration(minutes: 5),
  }) {
    if (!fromRetained) {
      return now.difference(receivedAt) <= liveTimeout;
    }
    if (timestampMs <= 0) return false;
    final ageMs = now.millisecondsSinceEpoch - timestampMs;
    return ageMs >= -const Duration(minutes: 2).inMilliseconds &&
        ageMs <= retainedMaxAge.inMilliseconds;
  }
}

enum ShuttleLiveStatus {
  disconnected,
  connecting,
  connected,
  error,
}

@immutable
class ShuttleLiveSnapshot {
  const ShuttleLiveSnapshot({
    this.status = ShuttleLiveStatus.disconnected,
    this.activeBuses = const [],
    this.totalKnownBuses = 0,
    this.lastUpdatedAt,
    this.errorMessage,
  });

  final ShuttleLiveStatus status;
  final List<LiveShuttleBus> activeBuses;
  final int totalKnownBuses;
  final DateTime? lastUpdatedAt;
  final String? errorMessage;

  ShuttleLiveSnapshot copyWith({
    ShuttleLiveStatus? status,
    List<LiveShuttleBus>? activeBuses,
    int? totalKnownBuses,
    DateTime? lastUpdatedAt,
    String? errorMessage,
    bool clearError = false,
  }) {
    return ShuttleLiveSnapshot(
      status: status ?? this.status,
      activeBuses: activeBuses ?? this.activeBuses,
      totalKnownBuses: totalKnownBuses ?? this.totalKnownBuses,
      lastUpdatedAt: lastUpdatedAt ?? this.lastUpdatedAt,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// 精简 MQTT 3.1.1 报文编解码器（零第三方依赖，仅覆盖 CONNECT/SUBSCRIBE/PUBLISH/PINGREQ）
class MqttPacketCodec {
  MqttPacketCodec._();

  static const int typeConnect = 1;
  static const int typeConnAck = 2;
  static const int typePublish = 3;
  static const int typeSubscribe = 8;
  static const int typeSubAck = 9;
  static const int typePingReq = 12;
  static const int typePingResp = 13;
  static const int typeDisconnect = 14;

  static Uint8List encodeRemainingLength(int value) {
    var n = value;
    final out = <int>[];
    do {
      var encoded = n % 128;
      n ~/= 128;
      if (n > 0) encoded |= 0x80;
      out.add(encoded);
    } while (n > 0);
    return Uint8List.fromList(out);
  }

  /// 返回 (remainingLength, bytesConsumed)，若数据不完整则返回 null
  static (int, int)? decodeRemainingLength(Uint8List data, int offset) {
    var multiplier = 1;
    var value = 0;
    var index = offset;
    for (var i = 0; i < 4; i++) {
      if (index >= data.length) return null;
      final byte = data[index++];
      value += (byte & 0x7F) * multiplier;
      if ((byte & 0x80) == 0) {
        return (value, index - offset);
      }
      multiplier *= 128;
    }
    throw const FormatException('MQTT remaining length exceeds 4 bytes');
  }

  static Uint8List _encodeUtf8String(String s) {
    final bytes = utf8.encode(s);
    final builder = BytesBuilder(copy: false)
      ..addByte((bytes.length >> 8) & 0xFF)
      ..addByte(bytes.length & 0xFF)
      ..add(bytes);
    return builder.takeBytes();
  }

  static Uint8List buildConnectPacket(
    String clientId, {
    int keepAliveSec = 30,
  }) {
    final variableHeader = <int>[
      0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, // "MQTT"
      0x04, // Protocol Level 4 (MQTT 3.1.1)
      0x02, // Connect Flags: CleanSession = 1 (anonymous)
      (keepAliveSec >> 8) & 0xFF,
      keepAliveSec & 0xFF,
    ];
    final payload = _encodeUtf8String(clientId);
    final remaining = variableHeader.length + payload.length;
    final builder = BytesBuilder(copy: false)
      ..addByte(typeConnect << 4)
      ..add(encodeRemainingLength(remaining))
      ..add(variableHeader)
      ..add(payload);
    return builder.takeBytes();
  }

  static Uint8List buildSubscribePacket(int packetId, String topic) {
    final topicBytes = _encodeUtf8String(topic);
    final body = BytesBuilder(copy: false)
      ..addByte((packetId >> 8) & 0xFF)
      ..addByte(packetId & 0xFF)
      ..add(topicBytes)
      ..addByte(0x00); // QoS 0
    final bodyBytes = body.takeBytes();
    final builder = BytesBuilder(copy: false)
      ..addByte((typeSubscribe << 4) | 0x02) // SUBSCRIBE fixed header flags = 0010
      ..add(encodeRemainingLength(bodyBytes.length))
      ..add(bodyBytes);
    return builder.takeBytes();
  }

  static Uint8List buildPingReqPacket() =>
      Uint8List.fromList(const [typePingReq << 4, 0x00]);

  static Uint8List buildDisconnectPacket() =>
      Uint8List.fromList(const [typeDisconnect << 4, 0x00]);

  /// 解析单个 MQTT PUBLISH 报文的 (topic, payload, retain)
  static ({String topic, Uint8List payload, bool retained})? parsePublishPacket(
    MqttRawPacket packet,
  ) {
    if (packet.type != typePublish) return null;
    final body = packet.body;
    if (body.length < 2) return null;
    final topicLen = (body[0] << 8) | body[1];
    if (body.length < 2 + topicLen) return null;
    final topic = utf8.decode(
      body.sublist(2, 2 + topicLen),
      allowMalformed: true,
    );
    final qos = (packet.flags >> 1) & 0x03;
    var payloadStart = 2 + topicLen;
    if (qos > 0) {
      if (body.length < payloadStart + 2) return null;
      payloadStart += 2; // skip packet identifier
    }
    final retained = (packet.flags & 0x01) != 0;
    return (
      topic: topic,
      payload: Uint8List.sublistView(body, payloadStart),
      retained: retained,
    );
  }

  /// 解析青程出行 GPS JSON 载荷为 [LiveShuttleBus]
  static LiveShuttleBus? parseBusPayload(
    Uint8List payloadBytes, {
    required bool retained,
    DateTime? receivedAt,
  }) {
    if (payloadBytes.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(payloadBytes, allowMalformed: true));
      if (decoded is! Map<String, dynamic>) return null;

      final busId = (decoded['bus_id'] ?? decoded['busId'] ?? '').toString().trim();
      if (busId.isEmpty) return null;

      final lat = _toDouble(decoded['latbd'] ?? decoded['lat'] ?? decoded['latitude']);
      final lng = _toDouble(decoded['lonbd'] ?? decoded['lng'] ?? decoded['longitude']);
      if (lat == null || lng == null) return null;
      // 校验坐标落在韶关学院及周边合理范围内，剔除 0,0 等漂移点
      if (lat < 24.70 || lat > 24.86 || lng < 113.55 || lng > 113.78) {
        return null;
      }

      final rawCode = (decoded['bus_code'] ?? decoded['busCode'] ?? '').toString().trim();
      final busCode = rawCode.isEmpty ? '小白车' : rawCode;
      final rawDir = _toDouble(decoded['direction']) ?? 0.0;
      final normalizedDir = ((rawDir % 360) + 360) % 360;
      final ts = _toInt(decoded['timestamp']) ?? 0;

      return LiveShuttleBus(
        busId: busId,
        busCode: busCode,
        location: LatLng(lat, lng),
        directionDeg: normalizedDir,
        timestampMs: ts,
        receivedAt: receivedAt ?? DateTime.now(),
        fromRetained: retained,
      );
    } catch (_) {
      return null;
    }
  }

  static double? _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  static int? _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }
}

@immutable
class MqttRawPacket {
  const MqttRawPacket({
    required this.type,
    required this.flags,
    required this.body,
  });

  final int type;
  final int flags;
  final Uint8List body;
}

/// MQTT 流式解包缓冲器（兼容 WebSocket 分片拆包与多报文粘包）
class MqttStreamParser {
  static const int _maxBufferBytes = 65536;
  final List<int> _buffer = <int>[];

  List<MqttRawPacket> addChunk(List<int> chunk) {
    if (chunk.isEmpty) return const [];
    if (_buffer.length + chunk.length > _maxBufferBytes) {
      _buffer.clear();
      return const [];
    }
    _buffer.addAll(chunk);

    final fullBytes = Uint8List.fromList(_buffer);
    final packets = <MqttRawPacket>[];
    var offset = 0;

    while (offset < fullBytes.length) {
      if (fullBytes.length - offset < 2) break;
      final firstByte = fullBytes[offset];
      final decodedLen =
          MqttPacketCodec.decodeRemainingLength(fullBytes, offset + 1);
      if (decodedLen == null) break;

      final (remainingLen, lenBytes) = decodedLen;
      final totalPacketLen = 1 + lenBytes + remainingLen;
      if (fullBytes.length - offset < totalPacketLen) break;

      final bodyStart = offset + 1 + lenBytes;
      final bodyEnd = offset + totalPacketLen;
      packets.add(
        MqttRawPacket(
          type: (firstByte >> 4) & 0x0F,
          flags: firstByte & 0x0F,
          body: Uint8List.fromList(
            Uint8List.sublistView(fullBytes, bodyStart, bodyEnd),
          ),
        ),
      );
      offset += totalPacketLen;
    }

    if (offset > 0) {
      _buffer.removeRange(0, offset);
    }
    return packets;
  }

  void clear() => _buffer.clear();
}

/// 韶关学院「学院小白」实时车位追踪服务
///
/// 匿名订阅青程出行公开 MQTT over WebSocket 频道（零个人凭证），
/// 实时推送校本部所有在线小白车经纬度与车头朝向。
class ShuttleLiveService {
  ShuttleLiveService({
    this.endpoint = defaultEndpoint,
    this.topic = defaultTopic,
    Future<WebSocket> Function(String url, {Iterable<String>? protocols})?
        socketConnector,
  }) : _socketConnector = socketConnector ?? WebSocket.connect;

  static const String defaultEndpoint = 'wss://ws.buswee.com/mqtt';
  static const String defaultPoiId = '1820674733731057666';
  static const String defaultTopic = '/poi/$defaultPoiId/bus/+/gps';

  final String endpoint;
  final String topic;
  final Future<WebSocket> Function(String url, {Iterable<String>? protocols})
      _socketConnector;

  final ValueNotifier<ShuttleLiveSnapshot> notifier =
      ValueNotifier<ShuttleLiveSnapshot>(const ShuttleLiveSnapshot());

  final Map<String, LiveShuttleBus> _buses = <String, LiveShuttleBus>{};
  final MqttStreamParser _parser = MqttStreamParser();
  final Random _random = Random();

  WebSocket? _socket;
  StreamSubscription<dynamic>? _socketSub;
  Timer? _pingTimer;
  Timer? _handshakeTimer;
  Timer? _pruneTimer;
  Timer? _reconnectTimer;

  bool _disposed = false;
  bool _running = false;
  int _reconnectAttempt = 0;
  int _connectGen = 0;

  ShuttleLiveSnapshot get snapshot => notifier.value;

  void start() {
    if (_disposed || _running) return;
    _running = true;
    _pruneTimer ??= Timer.periodic(
      const Duration(seconds: 15),
      (_) => _emitSnapshot(),
    );
    unawaited(_connect());
  }

  void stop() {
    _running = false;
    _connectGen++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _pruneTimer?.cancel();
    _pruneTimer = null;
    _closeSocket(sendDisconnect: true);
    if (!_disposed) {
      notifier.value = snapshot.copyWith(
        status: ShuttleLiveStatus.disconnected,
        clearError: true,
      );
    }
  }

  void dispose() {
    stop();
    _disposed = true;
    notifier.dispose();
  }

  Future<void> _connect() async {
    if (_disposed || !_running) return;

    final gen = ++_connectGen;
    _closeSocket(sendDisconnect: false);
    _parser.clear();
    notifier.value = snapshot.copyWith(
      status: ShuttleLiveStatus.connecting,
      clearError: true,
    );

    try {
      final connection = _socketConnector(
        endpoint,
        protocols: const ['mqtt'],
      );
      const timeout = Duration(seconds: 8);
      final ws = await connection.timeout(timeout, onTimeout: () {
        // Future.timeout 不会取消底层连接，迟到的 socket 仍需主动关闭。
        connection.then<void>((lateSocket) async {
          await lateSocket.close();
        }).ignore();
        throw TimeoutException('实时通道连接超时');
      });

      // 若在握手期间发生 stop()/重新 start()/dispose()，立刻关闭过期连接防止孤儿 Socket 泄漏
      if (_disposed || !_running || gen != _connectGen) {
        unawaited(ws.close().catchError((_) {}));
        return;
      }

      _socket = ws;
      ws.pingInterval = const Duration(seconds: 25);

      _socketSub = ws.listen(
        (data) {
          if (gen != _connectGen) return;
          _onSocketData(data, gen);
        },
        onError: (Object error) {
          if (gen != _connectGen) return;
          _handleDisconnect('实时通道异常', gen);
        },
        onDone: () {
          if (gen != _connectGen) return;
          _handleDisconnect('连接已断开，重连中…', gen);
        },
        cancelOnError: true,
      );

      final clientId =
          'sgu_box_${DateTime.now().millisecondsSinceEpoch}_${_random.nextInt(9999)}';
      _handshakeTimer = Timer(timeout, () {
        _handleDisconnect('实时通道握手超时，重连中…', gen);
      });
      ws.add(MqttPacketCodec.buildConnectPacket(clientId, keepAliveSec: 30));
    } catch (_) {
      if (gen != _connectGen) return;
      _handleDisconnect('无法连接实时车位服务', gen);
    }
  }

  void _onSocketData(dynamic data, int gen) {
    if (_disposed || !_running || gen != _connectGen) return;
    List<int> bytes;
    if (data is Uint8List) {
      bytes = data;
    } else if (data is List<int>) {
      bytes = data;
    } else if (data is String) {
      bytes = utf8.encode(data);
    } else {
      return;
    }

    List<MqttRawPacket> packets;
    try {
      packets = _parser.addChunk(bytes);
    } catch (_) {
      _parser.clear();
      return;
    }

    var changed = false;
    for (final packet in packets) {
      if (packet.type == MqttPacketCodec.typeConnAck) {
        final returnCode = packet.body.length >= 2 ? packet.body[1] : -1;
        if (returnCode == 0) {
          _handshakeTimer?.cancel();
          _handshakeTimer = null;
          _reconnectAttempt = 0;
          _socket?.add(MqttPacketCodec.buildSubscribePacket(1, topic));
          _startPingTimer(gen);
          notifier.value = snapshot.copyWith(
            status: ShuttleLiveStatus.connected,
            clearError: true,
          );
        } else {
          _handleDisconnect('实时通道握手失败 ($returnCode)', gen);
          return;
        }
      } else if (packet.type == MqttPacketCodec.typePublish) {
        final pub = MqttPacketCodec.parsePublishPacket(packet);
        if (pub == null) continue;
        final bus = MqttPacketCodec.parseBusPayload(
          pub.payload,
          retained: pub.retained,
        );
        if (bus != null) {
          _buses[bus.busId] = bus;
          changed = true;
        }
      }
    }

    if (changed) {
      _emitSnapshot(updatedNow: true);
    }
  }

  void _emitSnapshot({bool updatedNow = false}) {
    if (_disposed) return;
    final now = DateTime.now();
    final active = _buses.values
        .where((b) => b.isActiveAt(now))
        .toList(growable: false)
      ..sort((a, b) => a.busCode.compareTo(b.busCode));

    notifier.value = snapshot.copyWith(
      activeBuses: active,
      totalKnownBuses: _buses.length,
      lastUpdatedAt: updatedNow ? now : snapshot.lastUpdatedAt,
    );
  }

  void _startPingTimer(int gen) {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (gen != _connectGen) return;
      final ws = _socket;
      if (ws == null || ws.readyState != WebSocket.open) return;
      try {
        ws.add(MqttPacketCodec.buildPingReqPacket());
      } catch (_) {
        _handleDisconnect('心跳超时，重连中…', gen);
      }
    });
  }

  void _handleDisconnect(String reason, int gen) {
    if (_disposed || !_running || gen != _connectGen) return;
    _pingTimer?.cancel();
    _pingTimer = null;
    _closeSocket(sendDisconnect: false);

    notifier.value = snapshot.copyWith(
      status: ShuttleLiveStatus.error,
      errorMessage: reason,
    );

    _reconnectTimer?.cancel();
    final delaySec = min(15, 2 << min(_reconnectAttempt, 3));
    _reconnectAttempt++;
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (_disposed || !_running || gen != _connectGen) return;
      unawaited(_connect());
    });
  }

  void _closeSocket({required bool sendDisconnect}) {
    _handshakeTimer?.cancel();
    _handshakeTimer = null;
    _socketSub?.cancel();
    _socketSub = null;
    final ws = _socket;
    _socket = null;
    if (ws != null) {
      if (sendDisconnect && ws.readyState == WebSocket.open) {
        try {
          ws.add(MqttPacketCodec.buildDisconnectPacket());
        } catch (_) {}
      }
      unawaited(ws.close().catchError((_) {}));
    }
  }
}
