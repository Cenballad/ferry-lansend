import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ferry/core/dirs.dart';
import 'package:ferry/core/protocol.dart';
import 'package:ferry/core/receiver.dart';
import 'package:ferry/core/sender.dart';
import 'package:test/test.dart';

/// 「可被发现」开关的**协议级**验证。
///
/// 这是整个功能最关键的一条承诺，也是最容易写错的地方：
///   关闭开关 → 对方**搜不到**你（UDP 不回应）
///   但         → 扫你的码**照样能连上**（TCP 配对不受影响）
///
/// 只测"状态机算出来的布尔值"是不够的——那只能证明变量对，
/// 不能证明"网线上真的没回包 / 真的还能配对"。
/// 所以这里起真实引擎、发真实 UDP 探测、跑真实 TCP 配对。
void main() {
  late Directory root;
  late AppDirs dirs;
  late ReceiveEngine receiver;
  late SendEngine sender;
  var tcpPort = 48100;
  var udpPort = 48110;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pelican_disc_');
    dirs = FixedDirs(root.path.replaceAll(r'\', '/'));
    tcpPort += 2;
    udpPort += 2;
    receiver = ReceiveEngine(dirs: dirs, port: tcpPort, discoveryPort: udpPort);
    sender = SendEngine(dirs: dirs);
    // 默认是关的，正好用来验证"关着不回应"。
    await receiver.start(deviceName: '接收端');
  });

  tearDown(() async {
    await receiver.stop();
    sender.cancel();
    try {
      await root.delete(recursive: true);
    } on Object {
      // best effort
    }
  });

  Future<File> makeFile(String name, int size) async {
    final f = File('${root.path}/$name');
    await f.writeAsBytes(List<int>.generate(size, (i) => (i * 31 + 7) % 256));
    return f;
  }

  /// 向接收端的发现端口发一个探测包，等一段时间看有没有回包。
  ///
  /// 返回收到的第一个回包内容（没有则 null）。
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

    final payload = utf8.encode(jsonEncode({
      'pelican': 'discover',
      'v': Proto.version,
    }));
    socket.send(payload, InternetAddress('127.0.0.1'), udpPort);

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
      final reply = await probe();
      expect(reply, isNull, reason: '关着开关还回包，说明别人照样能搜到你');
    });

    test('打开后会回应探测包', () async {
      receiver.setDiscoverable(true);
      final reply = await probe();
      expect(reply, isNotNull, reason: '开着开关却不回包，别人搜不到你');
      expect(reply, contains('"pelican":"here"'));
    });

    test('中途关掉后立刻停止回应', () async {
      receiver.setDiscoverable(true);
      expect(await probe(), isNotNull);

      receiver.setDiscoverable(false);
      expect(await probe(), isNull, reason: '关掉后应当马上不再回包');
    });
  });

  group('TCP 配对不受开关影响', () {
    test('开关关着时，扫码配对仍然能连上并传完文件', () async {
      // 这是最核心的一条：关掉"可被发现"只是不再主动告诉别人"我在"，
      // 扫码走的是 TCP，必须照常可用。
      receiver.setDiscoverable(false);

      final file = await makeFile('still-works.txt', 4096);
      await sender.addPicked([
        PickedFile(file.path, name: 'still-works.txt'),
      ]);

      // 走扫码路径：带 token 的 pair 请求。
      final token = receiver.state.token;
      expect(token, isNotEmpty, reason: '监听起来后应当已经生成了配对码');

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
        reason: '开关关着时扫码配对失败了——那用户就真的收不到文件了',
      );

      // 文件确实落盘了
      final saved = Directory('${root.path}/documents')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.contains('still-works'))
          .toList();
      expect(saved, isNotEmpty, reason: '文件没有落盘');
      expect(await saved.first.length(), 4096);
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
    test('开关变化会反映到接收状态里', () async {
      receiver.setDiscoverable(true);
      expect(receiver.state.discoverable, isTrue);

      receiver.setDiscoverable(false);
      expect(receiver.state.discoverable, isFalse);
    });

    test('重复设同一个值不会产生多余的状态推送', () async {
      receiver.setDiscoverable(true);
      final before = receiver.state;

      receiver.setDiscoverable(true);
      // 状态对象应当还是同一个（没有重新 emit）
      expect(identical(receiver.state, before), isTrue);
    });
  });
}

/// 固定到临时目录的 AppDirs，避免碰真实用户数据。
class FixedDirs extends AppDirs {
  FixedDirs(this._root);

  final String _root;

  Directory _sub(String name) {
    final d = Directory('$_root/$name');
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
