import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sgu_box/features/shuttle/data/shuttle_live_service.dart';

class _MockSocket extends Fake implements WebSocket {
  bool closed = false;
  @override
  Duration? pingInterval;
  @override
  int get readyState => closed ? WebSocket.closed : WebSocket.open;
  @override
  Future<void> close([int? code, String? reason]) async {
    closed = true;
  }

  @override
  void add(dynamic data) {}
  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      StreamController<dynamic>.broadcast().stream.listen(
            onData,
            onDone: onDone,
            onError: onError,
            cancelOnError: cancelOnError,
          );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('WebSocket 超时后迟到的连接也应关闭', (tester) async {
    final pending = Completer<WebSocket>();
    final s = ShuttleLiveService(
      socketConnector: (_, {protocols}) => pending.future,
    );
    final socket = _MockSocket();
    s.start();
    await tester.pump(const Duration(seconds: 9));
    expect(s.snapshot.status, ShuttleLiveStatus.error);
    pending.complete(socket);
    await tester.pump();
    s.dispose();
    expect(socket.closed, true);
  });
  testWidgets('WebSocket 已连接但 MQTT 无响应时应有握手超时', (tester) async {
    final socket = _MockSocket();
    final s = ShuttleLiveService(
      socketConnector: (_, {protocols}) async => socket,
    );
    s.start();
    await tester.pump();
    await tester.pump(const Duration(minutes: 2));
    final status = s.snapshot.status;
    final closed = socket.closed;
    s.dispose();
    expect(closed || status != ShuttleLiveStatus.connecting, true);
  });
}
