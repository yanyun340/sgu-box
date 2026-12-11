import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sgu_box/features/shuttle/data/shuttle_live_service.dart';

void main() {
  group('MqttPacketCodec & MqttStreamParser 协议测试', () {
    test('变长长度编解码在单字节与多字节边界保持一致', () {
      for (final value in [0, 1, 127, 128, 199, 16383, 16384]) {
        final encoded = MqttPacketCodec.encodeRemainingLength(value);
        final decoded = MqttPacketCodec.decodeRemainingLength(encoded, 0);
        expect(decoded, isNotNull);
        expect(decoded!.$1, value);
        expect(decoded.$2, encoded.length);
      }
    });

    test('匿名 CONNECT 与 SUBSCRIBE 报文格式正确且不含账号密码标志', () {
      final connect = MqttPacketCodec.buildConnectPacket('sgu_test_1');
      expect(connect[0], 0x10);
      // 固定头 2B + 协议名长度 2B + "MQTT" 4B + level 1B + flags 1B
      expect(utf8.decode(connect.sublist(4, 8)), 'MQTT');
      expect(connect[8], 0x04);
      expect(connect[9], 0x02); // 仅 CleanSession=1，匿名无认证位

      final sub = MqttPacketCodec.buildSubscribePacket(
        1,
        ShuttleLiveService.defaultTopic,
      );
      expect(sub[0], 0x82);
    });

    test('支持逐字节拆包与双包粘包解析真实青程出行 PUBLISH 帧', () {
      const sampleBase64 =
          'MccBADQvcG9pLzE4MjA2NzQ3MzM3MzEwNTc2NjYvYnVzLzE4MjMzMjQzMjY5NDM4ODczNjEvZ3BzeyJidXNfaWQiOiIxODIzMzI0MzI2OTQzODg3MzYxIiwiYnVzX2NvZGUiOiI35Y+36L2mIiwibGF0YmQiOjI0Ljc3Mjc3LCJsb25iZCI6MTEzLjY2NzA2LCJkaXJlY3Rpb24iOjEwNy4wMTAwMDAyMjg4ODE4NCwidGltZXN0YW1wIjoxNzY4MDM3Mjg5MjA4fQ==';
      final rawFrame = base64Decode(sampleBase64);

      // 1. 拆包测试（每次只喂 7 字节）
      final parserSplit = MqttStreamParser();
      final splitPackets = <MqttRawPacket>[];
      for (var i = 0; i < rawFrame.length; i += 7) {
        final end = (i + 7 > rawFrame.length) ? rawFrame.length : i + 7;
        splitPackets.addAll(parserSplit.addChunk(rawFrame.sublist(i, end)));
      }
      expect(splitPackets.length, 1);

      final pub = MqttPacketCodec.parsePublishPacket(splitPackets.first);
      expect(pub, isNotNull);
      expect(pub!.retained, isTrue);
      expect(
        pub.topic,
        '/poi/1820674733731057666/bus/1823324326943887361/gps',
      );

      final bus = MqttPacketCodec.parseBusPayload(
        pub.payload,
        retained: pub.retained,
      );
      expect(bus, isNotNull);
      expect(bus!.busId, '1823324326943887361');
      expect(bus.busCode, '7号车');
      expect(bus.location.latitude, closeTo(24.77277, 1e-5));
      expect(bus.location.longitude, closeTo(113.66706, 1e-5));
      expect(bus.directionDeg, closeTo(107.01, 1e-2));

      // 2. 粘包测试（两帧合并在一个 chunk）
      final parserMerged = MqttStreamParser();
      final merged = Uint8List.fromList([...rawFrame, ...rawFrame]);
      final mergedPackets = parserMerged.addChunk(merged);
      expect(mergedPackets.length, 2);
    });
  });

  group('LiveShuttleBus 解析容错与在线过滤测试', () {
    test('超 360 度朝向正确归一化，越界坐标与非法 JSON 安全过滤', () {
      final over360 = utf8.encode(
        '{"bus_id":"b6","bus_code":"6号车","latbd":24.77351,"lonbd":113.67623,"direction":373.54,"timestamp":1796959000000}',
      );
      final bus = MqttPacketCodec.parseBusPayload(
        Uint8List.fromList(over360),
        retained: false,
      );
      expect(bus, isNotNull);
      expect(bus!.directionDeg, closeTo(13.54, 1e-2));

      final outOfBounds = utf8.encode(
        '{"bus_id":"bad","bus_code":"幽灵车","latbd":0.0,"lonbd":0.0,"direction":0,"timestamp":0}',
      );
      expect(
        MqttPacketCodec.parseBusPayload(
          Uint8List.fromList(outOfBounds),
          retained: false,
        ),
        isNull,
      );

      expect(
        MqttPacketCodec.parseBusPayload(
          Uint8List.fromList(utf8.encode('{invalid-json')),
          retained: false,
        ),
        isNull,
      );
    });

    test('过滤过期的 retained 历史停运车，保留近 3 分钟实时推送活跃车', () {
      final now = DateTime(2026, 12, 11, 11, 30);

      final staleRetained = LiveShuttleBus(
        busId: 'old',
        busCode: '3号车',
        location: const LatLng(24.773, 113.667),
        directionDeg: 90,
        timestampMs: now
            .subtract(const Duration(days: 3))
            .millisecondsSinceEpoch,
        receivedAt: now,
        fromRetained: true,
      );
      expect(staleRetained.isActiveAt(now), isFalse);

      final freshRetained = LiveShuttleBus(
        busId: 'fresh',
        busCode: '1号车',
        location: const LatLng(24.773, 113.667),
        directionDeg: 90,
        timestampMs: now
            .subtract(const Duration(minutes: 2))
            .millisecondsSinceEpoch,
        receivedAt: now,
        fromRetained: true,
      );
      expect(freshRetained.isActiveAt(now), isTrue);

      final livePush = LiveShuttleBus(
        busId: 'live',
        busCode: '7号车',
        location: const LatLng(24.773, 113.667),
        directionDeg: 107,
        timestampMs: 0, // 即使车载 GPS 时钟异常，非 retain 实时推送仍按本机接收时间判定
        receivedAt: now.subtract(const Duration(seconds: 20)),
        fromRetained: false,
      );
      expect(livePush.isActiveAt(now), isTrue);
      expect(
        livePush.isActiveAt(now.add(const Duration(minutes: 4))),
        isFalse,
      );
    });
  });
}
