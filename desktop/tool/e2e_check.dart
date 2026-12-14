import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shiguang_desktop/core/dirs_desktop.dart';
import 'package:shiguang_desktop/core/discovery.dart';
import 'package:shiguang_desktop/core/protocol.dart';
import 'package:shiguang_desktop/core/receiver.dart';
import 'package:shiguang_desktop/core/sender.dart';

/// 端到端联调：在本机跑一个真实的接收端和一个真实的发送端，
/// 走完整的握手 + 传输 + 落盘流程。
///
/// 这比截图有价值得多——它能证明协议在 Windows 的 dart:io 上真的能跑通，
/// 而界面只是外壳。桌面端最容易出问题的恰恰是这一层。
Future<void> main() async {
  final root = Directory.systemTemp.createTempSync('shiguang_e2e_');
  final dirs = _Dirs(root);

  // 接收端绑定一个随机高位端口，避免和真实运行的实例抢 47821。
  final port = 47899;

  final receiver = ReceiveEngine(dirs: dirs, port: port);
  await receiver.start(deviceName: '测试电脑');
  print('receiver started, state=${receiver.state.phase}');
  print('receiver address=${receiver.state.primaryAddress}');
  print('receiver listening=${receiver.state.isListening}');

  // 造一个待发送的文件。
  final payload = List<int>.generate(512 * 1024, (i) => (i * 31) % 256);
  final src = File('${root.path}/hello.bin');
  await src.writeAsBytes(payload);
  print('source file: ${await src.length()} bytes');

  final sender = SendEngine(dirs: dirs);
  await sender.addPaths([src.path]);
  print('sender queued ${sender.state.items.length} file(s)');

  // 未配对路径：模拟"电脑/手机自动发现后直接发送"，接收端应弹确认。
  final peer = DiscoveredPeer(
    name: '测试电脑',
    host: '127.0.0.1',
    port: port,
    fingerprint: '',
    lastSeen: DateTime.now(),
  );

  final run = sender.sendToPeer(peer, deviceName: '测试手机');

  // 等接收端进入"待确认"。
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (receiver.state.pending == null) {
    if (DateTime.now().isAfter(deadline)) {
      print('FAIL: receiver never asked for confirmation');
      await receiver.stop();
      exit(1);
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  final pending = receiver.state.pending!;
  print('pending: sender=${pending.senderName} '
      'files=${pending.fileCount} bytes=${pending.totalBytes}');
  pending.resolve(true);
  await run;

  print('sender phase=${sender.state.phase} message=${sender.state.message}');

  final history = await receiver.loadHistory();
  print('received ${history.length} file(s)');

  if (history.isEmpty) {
    print('FAIL: nothing landed');
    await receiver.stop();
    exit(1);
  }

  final got = await File(history.first.path).readAsBytes();
  final same = got.length == payload.length &&
      List<int>.generate(payload.length, (i) => got[i] == payload[i] ? 0 : 1)
          .every((x) => x == 0);
  print('byte-identical: $same  (${got.length} bytes)');

  await receiver.stop();

  print('');
  print(same && history.isNotEmpty ? 'E2E OK' : 'E2E FAILED');
  exit(same ? 0 : 1);
}

/// 最小目录实现，全部指向临时目录。
class _Dirs extends AppDirs {
  _Dirs(this.root);
  final Directory root;

  @override
  Future<Directory> support() async {
    final d = Directory('${root.path}/support');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  @override
  Future<Directory> documents() async {
    final d = Directory('${root.path}/received');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }
}
