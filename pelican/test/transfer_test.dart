import 'dart:io';

import 'package:ferry/core/dirs.dart';
import 'package:ferry/core/discovery.dart';
import 'package:ferry/core/protocol.dart';
import 'package:ferry/core/receiver.dart';
import 'package:ferry/core/sender.dart';
import 'package:test/test.dart';

/// Drives a real receive engine and a real send engine over loopback TCP with
/// real files on disk. This is the test that actually proves the protocol.
void main() {
  late Directory root;
  late AppDirs dirs;
  late ReceiveEngine receiver;
  late SendEngine sender;
  var port = 48000;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pelican_test_');
    dirs = FixedDirs(root.path.replaceAll(r'\', '/'));
    port += 1;
    receiver = ReceiveEngine(dirs: dirs, port: port);
    sender = SendEngine(dirs: dirs);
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
    final bytes = List<int>.generate(size, (i) => (i * 31 + 7) % 256);
    await f.writeAsBytes(bytes);
    return f;
  }

  Future<void> waitFor(bool Function() predicate, {int seconds = 20}) async {
    final deadline = DateTime.now().add(Duration(seconds: seconds));
    while (!predicate()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('timed out waiting; send=${sender.state.phase} recv=${receiver.state.phase}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  group('protocol primitives', () {
    test('fileIdFor is stable and size-sensitive', () {
      final a = fileIdFor('photo.jpg', 1024, 1700000000000);
      final b = fileIdFor('photo.jpg', 1024, 1700000000000);
      final c = fileIdFor('photo.jpg', 1025, 1700000000000);
      expect(a, b);
      expect(a, isNot(c));
      expect(a.length, 16);
    });

    test('pair ticket round-trips through the QR payload', () {
      const ticket = PairTicket(
        host: '192.168.1.23',
        port: 47821,
        token: 'abcdef123456',
        deviceName: 'Pixel 7',
        fingerprint: 'abcdef123456',
      );
      final parsed = PairTicket.tryParse(ticket.encode());
      expect(parsed, isNotNull);
      expect(parsed!.host, '192.168.1.23');
      expect(parsed.port, 47821);
      expect(parsed.token, 'abcdef123456');
      expect(parsed.deviceName, 'Pixel 7');
    });

    test('garbage QR payloads are rejected', () {
      expect(PairTicket.tryParse('https://example.com'), isNull);
      expect(PairTicket.tryParse('pelican://pair'), isNull);
      expect(PairTicket.tryParse('not a uri at all'), isNull);
    });
  });

  group('transfer', () {
    test('sends one image and indexes it', () async {
      final file = await makeFile('one.jpg', 700 * 1024);
      await sender.addPaths([file.path]);
      expect(sender.state.items, hasLength(1));

      final ticket = PairTicket(
        host: '127.0.0.1',
        port: port,
        token: receiver.state.token,
        deviceName: '接收端',
        fingerprint: receiver.state.fingerprint,
      );
      await sender.sendTo(ticket, deviceName: '发送端');

      expect(sender.state.phase, SendPhase.done,
          reason: 'send failed: ${sender.state.message}');
      expect(sender.state.items.first.done, isTrue);

      final history = await receiver.loadHistory();
      expect(history, hasLength(1));
      expect(history.first.size, 700 * 1024);

      final saved = File(history.first.path);
      expect(await saved.exists(), isTrue);
      final original = await file.readAsBytes();
      final received = await saved.readAsBytes();
      expect(received.length, original.length);
      expect(received, original);
    });

    test('sends a batch in order', () async {
      final a = await makeFile('a.jpg', 120 * 1024);
      final b = await makeFile('b.mp4', 900 * 1024);
      await sender.addPaths([a.path, b.path]);

      await sender.sendTo(
        PairTicket(
          host: '127.0.0.1',
          port: port,
          token: receiver.state.token,
          deviceName: '接收端',
          fingerprint: receiver.state.fingerprint,
        ),
      );

      expect(sender.state.phase, SendPhase.done);
      final history = await receiver.loadHistory();
      expect(history.map((e) => e.name).toSet(), {'a.jpg', 'b.mp4'});
      expect(history.firstWhere((e) => e.name == 'b.mp4').isVideo, isTrue);
    });

    test('rejects a wrong token', () async {
      final file = await makeFile('c.jpg', 10 * 1024);
      await sender.addPaths([file.path]);
      await sender.sendTo(
        PairTicket(
          host: '127.0.0.1',
          port: port,
          token: 'deadbeefdead',
          deviceName: '假的',
          fingerprint: '',
        ),
      );
      expect(sender.state.phase, SendPhase.denied);
      expect(await receiver.loadHistory(), isEmpty);
    });

    test('resumes a partial file from the byte offset on disk', () async {
      final file = await makeFile('big.jpg', 2 * 1024 * 1024);
      final stat = await file.stat();
      final id = fileIdFor('big.jpg', 2 * 1024 * 1024, stat.modified.millisecondsSinceEpoch);

      // Simulate a previous interrupted attempt: half the bytes are spooled.
      final spool = await dirs.spool();
      final whole = await file.readAsBytes();
      final half = whole.sublist(0, 1024 * 1024);
      await File('${spool.path}/$id.part').writeAsBytes(half);

      await sender.addPaths([file.path]);
      await sender.sendTo(
        PairTicket(
          host: '127.0.0.1',
          port: port,
          token: receiver.state.token,
          deviceName: '接收端',
          fingerprint: receiver.state.fingerprint,
        ),
      );

      expect(sender.state.phase, SendPhase.done,
          reason: 'resume failed: ${sender.state.message}');
      final history = await receiver.loadHistory();
      expect(history, hasLength(1));
      expect(await File(history.first.path).readAsBytes(), whole);
    });

    test('reports a lost connection without losing the spool', () async {
      // Loopback is fast enough to finish small files before the cut lands, so
      // this uses a file big enough that the abort always beats the last chunk.
      final file = await makeFile('big2.jpg', 64 * 1024 * 1024);
      await sender.addPaths([file.path]);

      final ticket = PairTicket(
        host: '127.0.0.1',
        port: port,
        token: receiver.state.token,
        deviceName: '接收端',
        fingerprint: receiver.state.fingerprint,
      );
      final run = sender.sendTo(ticket);

      // Wait until the receiver has actually banked some bytes, then cut it.
      await waitFor(
        () => receiver.state.current?.absoluteReceived != null &&
            receiver.state.current!.absoluteReceived > 0,
      );
      // Pull the rug out mid-transfer.
      await receiver.stop();
      await run;

      expect(sender.state.phase, isNot(SendPhase.done));
      final spool = await dirs.spool();
      final parts = spool.listSync().whereType<File>().where((f) => f.path.endsWith('.part'));
      expect(parts, isNotEmpty, reason: 'the .part file is the resume point');
    });
    test('自动发现路径：未配对请求需对方接受后才开始传', () async {
      final file = await makeFile('found.jpg', 180 * 1024);
      await sender.addPaths([file.path]);

      // 没有配对码，走 sendToPeer。
      final peer = DiscoveredPeer(
        name: '对方的手机',
        host: '127.0.0.1',
        port: port,
        fingerprint: '',
        lastSeen: DateTime.now(),
      );

      final run = sender.sendToPeer(peer, deviceName: '我的手机');

      // 接收端应该进入"待确认"，而不是直接开始收。
      await waitFor(() => receiver.state.pending != null);
      final pending = receiver.state.pending!;
      expect(pending.senderName, '我的手机');
      expect(pending.fileCount, 1);
      expect(pending.totalBytes, 180 * 1024);

      // 用户在弹窗里点「接受」。
      pending.resolve(true);
      await run;

      expect(sender.state.phase, SendPhase.done,
          reason: 'send failed: ${sender.state.message}');
      final history = await receiver.loadHistory();
      expect(history, hasLength(1));
      expect(await File(history.first.path).readAsBytes(),
          await file.readAsBytes());
    });

    test('自动发现路径：拒绝后不落盘', () async {
      final file = await makeFile('rejected.jpg', 40 * 1024);
      await sender.addPaths([file.path]);

      final peer = DiscoveredPeer(
        name: '对方的手机',
        host: '127.0.0.1',
        port: port,
        fingerprint: '',
        lastSeen: DateTime.now(),
      );

      final run = sender.sendToPeer(peer);
      await waitFor(() => receiver.state.pending != null);
      receiver.state.pending!.resolve(false);
      await run;

      expect(sender.state.phase, SendPhase.denied);
      expect(await receiver.loadHistory(), isEmpty);
    });  });
}
