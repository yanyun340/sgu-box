import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sgu_box/features/water/data/quzhi_water_client.dart';
import 'package:sgu_box/features/water/domain/water_models.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final Map<String, dynamic> Function(RequestOptions options) handler;
  final List<String> paths = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.path);
    final body = handler(options);
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _creds = WaterCredentials(
  vendor: WaterVendor.quzhi,
  phone: '13800138000',
  token: 'login-code',
  userId: '10001',
  accountId: '20001',
  projectId: '905',
);

const _device = WaterDevice(
  vendor: WaterVendor.quzhi,
  deviceId: '18224',
  imeiOrSn: 'AA:BB:CC:DD:EE:FF',
  displayName: '热水器-1号楼-301',
);

QuzhiWaterClient _client(_FakeAdapter adapter) => QuzhiWaterClient(
    dio: Dio(BaseOptions(baseUrl: QuzhiWaterClient.baseUrl))
      ..httpClientAdapter = adapter);

void main() {
  group('趣智云水表绑定与状态', () {
    test('贴纸二维码 M/W 两种类型均可提取 MAC，兼容零宽字符', () {
      expect(
        QuzhiWaterClient.normalizeDeviceInput(
          '\uFEFFKLCXKJ-Water,M,a4c1386f229b\r\n',
        ),
        'A4:C1:38:6F:22:9B',
      );
      expect(
        QuzhiWaterClient.normalizeDeviceInput('KLCXKJ-Water,W,A4C1386F229B'),
        'A4:C1:38:6F:22:9B',
      );
    });

    test('resolveDevice 正确解析数值字符串，云端表不被误判为蓝牙/离线', () async {
      final adapter = _FakeAdapter((options) => {
            'success': true,
            'errorCode': 0,
            'data': {
              'snCode': 'QZXY20230001',
              'deviceId': 18224,
              'deviceName': '热水器-1号楼-301',
              'onlineStatusId': '1',
              'withholdMoney': '2.0',
              'isBle': 0,
            },
          });
      final device = await _client(adapter)
          .resolveDevice(_creds, 'KLCXKJ-Water,M,AABBCCDDEEFF');
      expect(adapter.paths.single, '/device/info/mac');
      expect(device.imeiOrSn, 'QZXY20230001');
      expect(device.displayName, '热水器-1号楼-301');
      expect(device.isBleOnly, isFalse);
      expect(device.isOnline, isTrue);
      expect(device.withholdFee, 2.0);
    });

    test('queryActiveOrder 在 errorCode=307 时仍能恢复本人的进行中订单', () async {
      final adapter = _FakeAdapter((options) => {
            'success': false,
            'errorCode': 307,
            'errorMessage': '设备正在使用中',
            'data': {
              'orderNo': 'ORDER-307',
              'state': 1,
              'snCode': 'AABBCCDDEEFF',
              'isOwner': true,
            },
          });
      final order =
          await _client(adapter).queryActiveOrder(_creds, device: _device);
      expect(order, isNotNull);
      expect(order!.orderNo, 'ORDER-307');
      expect(order.isActive, isTrue);
    });

    test('queryOrderStatus 空闲时结束订单，consumeMoney 按厘换算为元', () async {
      final adapter = _FakeAdapter((options) {
        if (options.path == '/order/tcpDevice/query/rateOrder/using') {
          return {
            'success': true,
            'errorCode': 0,
            'data': {'orderNo': null, 'isOwner': true},
          };
        }
        if (options.path == '/order/consumeOrder/result/query') {
          return {
            'success': true,
            'errorCode': 0,
            'data': {'orderNo': 'ORDER-1', 'consumeMoney': 40},
          };
        }
        return {'success': false, 'errorCode': 404};
      });
      final initial = WaterActiveOrder(
        vendor: WaterVendor.quzhi,
        orderNo: 'ORDER-1',
        imeiOrSn: 'AA:BB:CC:DD:EE:FF',
        startedAt: DateTime(2026, 12, 17, 22),
      );
      final result = await _client(adapter).queryOrderStatus(_creds, initial);
      expect(result.isActive, isFalse);
      expect(result.statusDesc, '已结束');
      expect(result.monetary, closeTo(0.04, 1e-9));
      expect(
        adapter.paths,
        containsAll([
          '/order/tcpDevice/query/rateOrder/using',
          '/order/consumeOrder/result/query',
        ]),
      );
    });

    test('startWater 在 downRateResult 首次返回 errorCode=1 时继续轮询并拿到订单号', () async {
      var confirmCalls = 0;
      final adapter = _FakeAdapter((options) {
        if (options.path == '/order/tcpDevice/downRate/rateOrder') {
          return {'success': true, 'errorCode': 0, 'data': null};
        }
        if (options.path == '/order/tcpDevice/query/downRateResult') {
          confirmCalls++;
          if (confirmCalls == 1) {
            return {
              'success': true,
              'errorCode': 1,
              'errorMessage': '网络通讯慢,请稍后再试',
              'data': null,
            };
          }
          return {
            'success': true,
            'errorCode': 0,
            'data': {
              'orderNo': 'ORDER-OPENED',
              'state': 1,
              'result': 0,
              'snCode': 'AABBCCDDEEFF',
            },
          };
        }
        return {'success': false, 'errorCode': 404};
      });
      final order = await _client(adapter).startWater(_creds, _device);
      expect(order.orderNo, 'ORDER-OPENED');
      expect(order.isActive, isTrue);
      expect(confirmCalls, 2);
    });

    test('stopWater 以 queryUsing 复核结束为准并立即返回', () async {
      final adapter = _FakeAdapter((options) {
        if (options.path == '/order/tcpDevice/query/rateOrder/using') {
          return {
            'success': true,
            'errorCode': 0,
            'data': {'orderNo': null, 'isOwner': true},
          };
        }
        return {'success': true, 'errorCode': 0, 'data': null};
      });
      final order = WaterActiveOrder(
        vendor: WaterVendor.quzhi,
        orderNo: 'ORDER-1',
        imeiOrSn: 'AA:BB:CC:DD:EE:FF',
        startedAt: DateTime(2026, 12, 17, 22),
      );
      await _client(adapter).stopWater(_creds, order);
      expect(adapter.paths, contains('/order/tcpDevice/closeOrder'));
      expect(
        adapter.paths,
        contains('/order/tcpDevice/query/rateOrder/using'),
      );
    });
  });
}
