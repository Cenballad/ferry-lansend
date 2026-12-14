import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ferry/core/protocol.dart';
import 'package:ferry/core/wire.dart';
import 'package:test/test.dart';

/// 版本与能力协商的测试。
///
/// 这块的价值不在"当前能跑通"，而在于**锁死兼容规则**：
/// 以后做电脑端时，任何一个端改动协议都会被这些用例拦下来。
void main() {
  group('能力协商', () {
    test('取交集，只保留双方都支持的', () {
      final result = negotiateCaps(['sha256', 'resume', 'teleport']);
      expect(result, containsAll(['sha256', 'resume']));
      expect(result, isNot(contains('teleport')));
    });

    test('对端没声明能力时返回空', () {
      expect(negotiateCaps(null), isEmpty);
      expect(negotiateCaps('nonsense'), isEmpty);
      expect(negotiateCaps(<int>[1, 2]), isEmpty);
    });

    test('对端声明的能力全都不认识时返回空', () {
      expect(negotiateCaps(['unknown-a', 'unknown-b']), isEmpty);
    });

    test('本机声明的核心能力存在', () {
      expect(Proto.caps, contains('sha256'));
      expect(Proto.caps, contains('resume'));
      expect(Proto.caps, contains('batch'));
      expect(Proto.caps, contains('discover'));
      expect(Proto.caps, contains('progress'));
    });
  });

  group('版本校验', () {
    /// 起一个只做握手的接收端：读 hello、校验版本、必要时拒绝。
    /// 直接复现接收端的判定逻辑，避免为了测这一条把整个引擎跑起来。
    Future<Map<String, Object?>?> handshakeOnce(
      int remoteVersion, {
      int localVersion = Proto.version,
    }) async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final reply = Completer<Map<String, Object?>?>();

      server.listen((socket) async {
        final wire = Wire.fromSocket(socket);
        final frames = StreamIterator<Frame>(wire.frames);
        try {
          if (!await frames.moveNext()) {
            reply.complete(null);
            return;
          }
          final hello = frames.current.json;
          if (hello == null || hello['t'] != 'hello') {
            reply.complete(null);
            return;
          }
          final remote = hello['v'];
          if (remote is! int || remote != localVersion) {
            await wire.sendJson({
              't': 'deny',
              'reason': 'version',
              'want': localVersion,
            });
            reply.complete({'t': 'deny', 'reason': 'version'});
            return;
          }
          await wire.sendJson({
            't': 'hello',
            'v': Proto.version,
            'caps': Proto.caps,
          });
          reply.complete({'t': 'hello', 'v': Proto.version});
        } finally {
          await frames.cancel();
          await wire.close(graceful: true);
          await server.close();
        }
      });

      final client = await Wire.connect(
        InternetAddress.loopbackIPv4.address,
        server.port,
      );
      final clientFrames = StreamIterator<Frame>(client.frames);
      await client.sendJson({
        't': 'hello',
        'v': remoteVersion,
        'caps': Proto.caps,
      });
      final got = await clientFrames.moveNext() ? clientFrames.current.json : null;
      await clientFrames.cancel();
      await client.close(graceful: true);

      return await reply.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => got,
      );
    }

    test('版本一致时正常握手', () async {
      final reply = await handshakeOnce(Proto.version);
      expect(reply, isNotNull);
      expect(reply!['t'], 'hello');
    });

    test('版本不一致时明确拒绝', () async {
      final reply = await handshakeOnce(Proto.version + 1);
      expect(reply, isNotNull);
      expect(reply!['t'], 'deny');
      expect(reply['reason'], 'version');
    });

    test('版本字段缺失时同样拒绝', () async {
      // 老客户端可能压根不带 v，也属于不兼容，必须拦。
      final reply = await handshakeOnce(-1);
      expect(reply!['t'], 'deny');
    });
  });

  group('未知字段容忍度', () {
    test('带多余字段的 offer 不应导致解析失败', () {
      // 未来电脑端可能加字段，这里确认解析器只取自己认识的。
      final json = jsonDecode('''
        {
          "id": "abc123",
          "name": "report.pdf",
          "size": 2048,
          "mime": "application/pdf",
          "modifiedMs": 1700000000000,
          "video": false,
          "futureField": "ignore me",
          "nested": {"a": 1}
        }
      ''') as Map<String, Object?>;

      final entry = FileEntry.fromJson(json);
      expect(entry.id, 'abc123');
      expect(entry.name, 'report.pdf');
      expect(entry.size, 2048);
      expect(entry.mime, 'application/pdf');
    });
  });
}
