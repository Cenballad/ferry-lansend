import 'dart:io';

import 'package:ferry/core/app_prefs.dart';
import 'package:ferry/core/dirs.dart';
import 'package:ferry/core/net_links.dart';
import 'package:test/test.dart';

/// 覆盖「手动输入 IP」与「上次的设备」两条兜底路径。
///
/// 这两条存在的意义：局域网发现被路由器 / ROM 掐掉时，
/// 用户仍然有办法把文件发出去，而不是只能看着空列表。
void main() {
  group('手动输入 IP', () {
    test('纯 IP 用默认端口 47821', () {
      expect(parseHostPort('192.168.1.23'), ('192.168.1.23', 47821));
    });

    test('IP 带端口', () {
      expect(parseHostPort(' 10.0.0.7:48000 '), ('10.0.0.7', 48000));
    });

    test('空串、域名、越界端口都拒绝', () {
      expect(parseHostPort(''), isNull);
      expect(parseHostPort('   '), isNull);
      expect(parseHostPort('example.com'), isNull);
      expect(parseHostPort('192.168.1.23:0'), isNull);
      expect(parseHostPort('192.168.1.23:70000'), isNull);
      expect(parseHostPort('192.168.1.23:abc'), isNull);
    });
  });

  group('上次的设备', () {
    late Directory root;
    late AppPrefs prefs;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('ferry_prefs_');
      prefs = AppPrefs(FixedDirs(root.path.replaceAll(r'\', '/')));
    });

    tearDown(() async {
      try {
        await root.delete(recursive: true);
      } on Object {
        // best effort
      }
    });

    test('没存过时返回 null', () async {
      expect(await prefs.lastPeer(), isNull);
    });

    test('写入后能原样读回', () async {
      await prefs.saveLastPeer(host: '192.168.1.9', port: 47821, name: 'Pixel 7');
      final peer = await prefs.lastPeer();
      expect(peer, isNotNull);
      expect(peer!.host, '192.168.1.9');
      expect(peer.port, 47821);
      expect(peer.name, 'Pixel 7');
    });

    test('只保留最近一次', () async {
      await prefs.saveLastPeer(host: '1.2.3.4', port: 1, name: '旧设备');
      await prefs.saveLastPeer(host: '5.6.7.8', port: 2, name: '新设备');
      expect((await prefs.lastPeer())!.name, '新设备');
    });
  });
}
