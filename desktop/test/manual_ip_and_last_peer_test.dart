import 'dart:io';

import 'package:shiguang_desktop/core/net_links.dart';
import 'package:shiguang_desktop/core/prefs.dart';
import 'package:flutter_test/flutter_test.dart';

/// 覆盖「手动输入 IP」与「上次的设备」两条兜底路径。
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
      expect(parseHostPort('example.com'), isNull);
      expect(parseHostPort('192.168.1.23:0'), isNull);
      expect(parseHostPort('192.168.1.23:70000'), isNull);
    });
  });

  group('上次的设备', () {
    late Directory tmp;
    late DesktopPrefs prefs;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('ferry_prefs_');
      prefs = await DesktopPrefs.loadIn(tmp.path);
    });

    tearDown(() async {
      try {
        await tmp.delete(recursive: true);
      } on Object {
        // best effort
      }
    });

    test('没存过时返回 null', () {
      expect(prefs.lastPeer(), isNull);
    });

    test('写入后能原样读回（重新 load 也一样）', () async {
      await prefs.saveLastPeer(host: '192.168.1.9', port: 47821, name: 'Pixel 7');
      final reloaded = await DesktopPrefs.loadIn(tmp.path);
      final peer = reloaded.lastPeer();
      expect(peer, isNotNull);
      expect(peer!.host, '192.168.1.9');
      expect(peer.port, 47821);
      expect(peer.name, 'Pixel 7');
    });

    test('只保留最近一次', () async {
      await prefs.saveLastPeer(host: '1.2.3.4', port: 1, name: '旧设备');
      await prefs.saveLastPeer(host: '5.6.7.8', port: 2, name: '新设备');
      expect(prefs.lastPeer()!.name, '新设备');
    });
  });
}
