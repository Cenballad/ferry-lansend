import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:shiguang_desktop/core/dirs_desktop.dart';
import 'package:shiguang_desktop/core/discovery.dart';
import 'package:shiguang_desktop/core/receiver.dart';

/// 「在发送界面扫到自己」的回归测试（电脑端）。
///
/// 现象：发送页的设备列表里出现本机（用户截图里的 REDMI 就是这台电脑）。
///
/// 原因：广播包会被**本机自己的**接收端收到并回包——同机开两个实例时
/// （电脑端关窗口缩进托盘、进程不退）尤其明显，于是"可以发给自己"。
///
/// 这里起一个真实的接收引擎，让发现器把探测包直接打到它身上，
/// 验证两件事：
///   1. 回应来自本机地址时被丢弃（列表为空）；
///   2. 同样的条件下不滤掉时**确实**能发现——否则第 1 条可能是"根本没回包"的假通过。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late ReceiveEngine receiver;
  late PeerDiscovery discovery;
  var tcpPort = 48500;
  var udpPort = 48550;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('shiguang_self_');
    tcpPort += 2;
    udpPort += 2;

    final dirs = _FixedDirs(root.path);
    receiver = ReceiveEngine(dirs: dirs, port: tcpPort, discoveryPort: udpPort);
    await receiver.start(deviceName: '本机');
    receiver.setDiscoverable(true);
  });

  tearDown(() async {
    await discovery.dispose();
    await receiver.stop();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  /// 发现器探测的目标固定成本机的接收端。
  /// 走直连而不是广播，是为了让"有没有收到回应"不受系统广播回环策略影响。
  PeerDiscovery buildDiscovery(Future<Set<String>> Function() selfLoader) {
    return PeerDiscovery(
      selfAddressLoader: selfLoader,
      testTargets: [(InternetAddress('127.0.0.1'), udpPort)],
    );
  }

  Future<void> settle([int ms = 900]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  test('本机地址的回应被丢弃，列表里不会出现自己', () async {
    discovery = buildDiscovery(() async => {'127.0.0.1'});
    await discovery.start();
    // 等够两轮探测，确保不是"第一轮还没回来"。
    await settle(2400);

    expect(
      discovery.current,
      isEmpty,
      reason: '把自己的回声当成了候选设备——用户会看到"发给自己"',
    );
  });

  test('对照组：不滤本机地址时确实能发现，说明上面的空列表不是没回包', () async {
    discovery = buildDiscovery(() async => <String>{});
    final first = discovery.peers.firstWhere((list) => list.isNotEmpty);

    await discovery.start();

    final found = await first.timeout(
      const Duration(seconds: 3),
      onTimeout: () => const <DiscoveredPeer>[],
    );
    expect(found, isNotEmpty, reason: '接收端回了包却没被记录，说明测试本身失效了');
    expect(found.first.host, '127.0.0.1');
    expect(found.first.name, '本机');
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
