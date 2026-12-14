import 'package:ferry/core/net_links.dart';
import 'package:test/test.dart';

/// 地址选择是这个 App 最容易"看起来没问题但实际选错"的一块：
/// 选错了，二维码就会指向一个对方永远连不上的 IP，而且界面上看不出来。
/// 所以这些用例覆盖的是真实遇到过的机型组合。
void main() {
  LinkAddress a(String iface, String ip) => LinkAddress(
        iface: iface,
        address: ip,
        kind: LinkSnapshot.classify(iface),
      );

  group('网卡分类', () {
    test('识别 Wi-Fi', () {
      expect(LinkSnapshot.classify('wlan0'), LinkKind.wifi);
      expect(LinkSnapshot.classify('wlan1'), LinkKind.wifi);
    });

    test('识别蜂窝（各家 ROM 命名不同）', () {
      expect(LinkSnapshot.classify('rmnet_data3'), LinkKind.cellular);
      expect(LinkSnapshot.classify('ccmni0'), LinkKind.cellular);
      expect(LinkSnapshot.classify('wwan0'), LinkKind.cellular);
    });

    test('识别热点与 VPN', () {
      expect(LinkSnapshot.classify('ap0'), LinkKind.hotspot);
      expect(LinkSnapshot.classify('swlan0'), LinkKind.hotspot);
      expect(LinkSnapshot.classify('tun0'), LinkKind.vpn);
    });

    test('未知网卡有兜底', () {
      expect(LinkSnapshot.classify('somethingweird'), LinkKind.other);
    });
  });

  group('地址选择', () {
    test('Wi-Fi 和蜂窝同时存在时，选 Wi-Fi', () {
      // 这正是用户截图里的情况：wlan0 + rmnet_data3。
      final picked = LinkSnapshot.pickForTest([
        a('rmnet_data3', '10.131.2.10'),
        a('wlan0', '192.168.31.162'),
      ]);
      expect(picked, isNotNull);
      expect(picked!.address, '192.168.31.162');
      expect(picked.kind, LinkKind.wifi);
    });

    test('只有蜂窝时，不给地址', () {
      final picked = LinkSnapshot.pickForTest([a('rmnet_data3', '10.131.2.10')]);
      expect(picked, isNull, reason: '运营商的 10.x 对方根本连不上');
    });

    test('只有 VPN 时，不给地址', () {
      final picked = LinkSnapshot.pickForTest([a('tun0', '10.8.0.2')]);
      expect(picked, isNull);
    });

    test('热点优先于未知网卡', () {
      final picked = LinkSnapshot.pickForTest([
        a('somethingweird', '192.168.1.5'),
        a('ap0', '192.168.43.1'),
      ]);
      expect(picked!.address, '192.168.43.1');
      expect(picked.kind, LinkKind.hotspot);
    });

    test('公网地址被排除', () {
      final picked = LinkSnapshot.pickForTest([a('wlan0', '203.0.113.7')]);
      expect(picked, isNull);
    });

    test('同类网卡优先 192.168 网段', () {
      final picked = LinkSnapshot.pickForTest([
        a('wlan0', '10.0.0.5'),
        a('wlan1', '192.168.1.9'),
      ]);
      expect(picked!.address, '192.168.1.9');
    });
  });

  group('私有网段判定', () {
    test('常见家庭网段', () {
      expect(LinkSnapshot.isPrivateV4('192.168.31.56'), isTrue);
      expect(LinkSnapshot.isPrivateV4('10.131.2.10'), isTrue);
      expect(LinkSnapshot.isPrivateV4('172.16.0.1'), isTrue);
      expect(LinkSnapshot.isPrivateV4('172.31.255.254'), isTrue);
    });

    test('非私有网段', () {
      expect(LinkSnapshot.isPrivateV4('172.32.0.1'), isFalse);
      expect(LinkSnapshot.isPrivateV4('8.8.8.8'), isFalse);
      expect(LinkSnapshot.isPrivateV4('126.0.0.1'), isFalse);
    });
  });
}
