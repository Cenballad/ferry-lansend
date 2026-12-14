import 'package:ferry/core/device_name.dart';
import 'package:ferry/core/discovery.dart';
import 'package:ferry/core/receiver.dart';
import 'package:test/test.dart';

void main() {
  group('设备名格式化', () {
    test('品牌与型号拼接', () {
      expect(DeviceName.formatForTest('Xiaomi', '12'), 'Xiaomi 12');
      expect(DeviceName.formatForTest('Redmi', 'K60'), 'Redmi K60');
    });

    test('型号已含品牌时不重复', () {
      // 很多 ROM 的 model 已经带了品牌前缀，直接拼会得到
      // "Xiaomi Xiaomi 12" 这种很蠢的结果。
      expect(DeviceName.formatForTest('Xiaomi', 'Xiaomi 12'), 'Xiaomi 12');
      expect(DeviceName.formatForTest('samsung', 'samsung SM-G991B'), 'Samsung SM-G991B');
    });

    test('缺字段时降级', () {
      expect(DeviceName.formatForTest('', 'Pixel 7'), 'Pixel 7');
      expect(DeviceName.formatForTest('OPPO', ''), 'OPPO');
      expect(DeviceName.formatForTest('', ''), isNull);
    });
  });

  group('待确认请求', () {
    test('接受与拒绝都只生效一次', () async {
      final p = PendingRequest(
        senderName: 'A',
        fileCount: 3,
        totalBytes: 1024,
        host: '192.168.1.2',
        arrivedAt: DateTime.now(),
      );
      expect(p.isResolved, isFalse);
      p.resolve(true);
      expect(p.isResolved, isTrue);
      expect(await p.decision, isTrue);

      // 用户手快点了两次「接受」再点「拒绝」，不应该翻盘。
      p.resolve(false);
      expect(await p.decision, isTrue);
    });
  });

  group('被发现设备', () {
    test('超过 12 秒未回应视为过期', () {
      final fresh = DiscoveredPeer(
        name: 'A',
        host: '192.168.1.2',
        port: 47821,
        fingerprint: 'abc',
        lastSeen: DateTime.now(),
      );
      expect(fresh.isStale, isFalse);

      final old = DiscoveredPeer(
        name: 'A',
        host: '192.168.1.2',
        port: 47821,
        fingerprint: 'abc',
        lastSeen: DateTime.now().subtract(const Duration(seconds: 20)),
      );
      expect(old.isStale, isTrue);
    });

    test('同一 IP+端口 视为同一台设备', () {
      final a = DiscoveredPeer(
        name: 'A',
        host: '192.168.1.2',
        port: 47821,
        fingerprint: 'x',
        lastSeen: DateTime.now(),
      );
      final b = DiscoveredPeer(
        name: 'A 改了名',
        host: '192.168.1.2',
        port: 47821,
        fingerprint: 'x',
        lastSeen: DateTime.now(),
      );
      expect(a.key, b.key);
    });
  });
}
