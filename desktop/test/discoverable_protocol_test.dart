import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:shiguang_desktop/core/dirs_desktop.dart';
import 'package:shiguang_desktop/core/protocol.dart';
import 'package:shiguang_desktop/core/receiver.dart';
import 'package:shiguang_desktop/core/sender.dart';

/// 「可被发现」开关的**协议级**验证（电脑端）。
///
/// 关键承诺：关闭开关只是不再回应 UDP 探测，**扫码走的 TCP 配对照常可用**。
/// 只测状态机的布尔值证明不了这件事，所以这里起真实引擎、发真实探测包、
/// 跑真实 TCP 配对。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late ReceiveEngine receiver;
  late SendEngine sender;
  var tcpPort = 48300;
  var udpPort = 48310;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('shiguang_disc_');
    tcpPort += 2;
    udpPort += 2;

    final dirs = _FixedDirs(root.path);
    receiver = ReceiveEngine(dirs: dirs, port: tcpPort, discoveryPort: udpPort);
    sender = SendEngine(dirs: dirs);
    await receiver.start(deviceName: '接收端');
  });

  tearDown(() async {
    await receiver.stop();
    sender.cancel();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  Future<File> makeFile(String name, int size) async {
    final f = File(p.join(root.path, name));
    await f.writeAsBytes(List<int>.generate(size, (i) => (i * 31 + 7) % 256));
    return f;
  }

  /// 向发现端口发探测包，等一段时间看有没有回包。
  Future<String?> probe({
    Duration wait = const Duration(milliseconds: 700),
  }) async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;
    final completer = Completer<String?>();

    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = socket.receive();
      if (dg == null) return;
      if (!completer.isCompleted) {
        completer.complete(utf8.decode(dg.data, allowMalformed: true));
      }
    });

    socket.send(
      utf8.encode(jsonEncode({'pelican': 'discover', 'v': Proto.version})),
      InternetAddress('127.0.0.1'),
      udpPort,
    );

    final result = await Future.any([
      completer.future,
      Future<String?>.delayed(wait, () => null),
    ]);
    socket.close();
    return result;
  }

  group('UDP 探测回应受开关控制', () {
    test('关闭时不回应探测包', () async {
      receiver.setDiscoverable(false);
      expect(await probe(), isNull, reason: '关着开关还回包，别人照样能搜到你');
    });

    test('打开后会回应探测包', () async {
      receiver.setDiscoverable(true);
      final reply = await probe();
      expect(reply, isNotNull);
      expect(reply, contains('"pelican":"here"'));
    });

    test('中途关掉后立刻停止回应', () async {
      receiver.setDiscoverable(true);
      expect(await probe(), isNotNull);
      receiver.setDiscoverable(false);
      expect(await probe(), isNull);
    });
  });

  group('TCP 配对不受开关影响', () {
    test('开关关着时，扫码配对仍然能连上并传完文件', () async {
      receiver.setDiscoverable(false);

      final file = await makeFile('still-works.txt', 4096);
      await sender.addPicked([
        PickedFile(file.path, name: 'still-works.txt'),
      ]);

      final token = receiver.state.token;
      expect(token, isNotEmpty);

      await sender.sendTo(
        PairTicket(
          host: '127.0.0.1',
          port: tcpPort,
          token: token,
          deviceName: '接收端',
          fingerprint: receiver.state.fingerprint,
        ),
        deviceName: '发送端',
      );

      expect(
        sender.state.phase,
        SendPhase.done,
        reason: '开关关着时扫码失败——那用户就真的收不到文件了',
      );

      // 文件确实落盘
      final saved = root
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.contains('still-works'))
          .toList();
      expect(saved, isNotEmpty, reason: '文件没有落盘');
      expect(saved.first.lengthSync(), 4096);
    });

    test('开关开着时，TCP 配对同样正常', () async {
      receiver.setDiscoverable(true);

      final file = await makeFile('works-too.txt', 2048);
      await sender.addPicked([PickedFile(file.path, name: 'works-too.txt')]);

      await sender.sendTo(
        PairTicket(
          host: '127.0.0.1',
          port: tcpPort,
          token: receiver.state.token,
          deviceName: '接收端',
          fingerprint: receiver.state.fingerprint,
        ),
        deviceName: '发送端',
      );

      expect(sender.state.phase, SendPhase.done);
    });
  });

  group('状态对外可见', () {
    test('开关变化会反映到接收状态里', () {
      receiver.setDiscoverable(true);
      expect(receiver.state.discoverable, isTrue);
      receiver.setDiscoverable(false);
      expect(receiver.state.discoverable, isFalse);
    });

    test('重复设同一个值不会产生多余的状态推送', () {
      receiver.setDiscoverable(true);
      final before = receiver.state;
      receiver.setDiscoverable(true);
      expect(identical(receiver.state, before), isTrue);
    });
  });
}

/// 固定到临时目录的 AppDirs。
class _FixedDirs extends AppDirs {
  _FixedDirs(this._root);

  final String _root;

  Directory _sub(String name) {
    final d = Directory(p.join(_root, name));
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  @override
  Future<Directory> support() async => _sub('support');

  @override
  Future<Directory> documents() async => _sub('documents');

  @override
  Future<Directory> externalRoot() async => _sub('external');
}
