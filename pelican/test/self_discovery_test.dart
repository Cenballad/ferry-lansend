import 'dart:io';

import 'package:ferry/core/dirs.dart';
import 'package:ferry/core/discovery.dart';
import 'package:ferry/core/receiver.dart';
import 'package:test/test.dart';

/// 「在发送界面扫到自己」的回归测试（手机端）。
///
/// 现象：发送页的设备列表里出现本机。
///
/// 原因：广播包会被**本机自己的**接收端收到并回包（部分系统会回环广播包），
/// 于是把自己列成"可以发过去"的候选。
///
/// 这里起一个真实的接收引擎，让发现器把探测包直接打到它身上，验证：
///   1. 回应来自本机地址时被丢弃（列表为空）；
///   2. 同样的条件下不滤掉时**确实**能发现——否则第 1 条可能是
///      "根本没回包"造成的假通过。
void main() {
  late Directory root;
  late ReceiveEngine receiver;
  late PeerDiscovery discovery;
  var tcpPort = 48200;
  var udpPort = 48250;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pelican_self_');
    tcpPort += 2;
    udpPort += 2;
    final dirs = FixedDirs(root.path.replaceAll(r'\', '/'));
    receiver = ReceiveEngine(dirs: dirs, port: tcpPort, discoveryPort: udpPort);
    await receiver.start(deviceName: '本机');
    receiver.setDiscoverable(true);
  });

  tearDown(() async {
    await discovery.dispose();
    await receiver.stop();
    try {
      await root.delete(recursive: true);
    } on Object {
      // best effort
    }
  });

  /// 探测目标固定成本机的接收端。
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
