import 'dart:io';

/// 网卡的角色。决定它在"能不能用来互传"这件事上的地位。
enum LinkKind {
  /// Wi-Fi 客户端（连别人热点或连路由器都算）。
  wifi,

  /// 本机开着热点。
  hotspot,

  /// 有线网（少数安卓设备 / 扩展坞）。
  ethernet,

  /// 蜂窝移动数据。
  cellular,

  /// VPN / 隧道，地址是虚拟的，对端连不到。
  vpn,

  /// 其它未知网卡。
  other,
}

/// 一块网卡上的一个 IPv4 地址。
class LinkAddress {
  const LinkAddress({
    required this.iface,
    required this.address,
    required this.kind,
  });

  final String iface;
  final String address;
  final LinkKind kind;

  /// 是否是私有网段地址。只有私有地址才可能被同一局域网内的另一台手机访问。
  bool get isPrivate => LinkSnapshot.isPrivateV4(address);

  /// 能否被同一局域网内的另一台设备直接连上。
  ///
  /// 蜂窝网和数据网的地址是运营商侧的 CGNAT，别的设备根本路由不到；
  /// VPN 的地址是虚拟的；这两类一律不算。
  bool get isReachablePeer => isPrivate && (kind == LinkKind.wifi ||
      kind == LinkKind.hotspot ||
      kind == LinkKind.ethernet ||
      kind == LinkKind.other);

  String get kindLabel {
    switch (kind) {
      case LinkKind.wifi:
        return 'Wi-Fi';
      case LinkKind.hotspot:
        return '热点';
      case LinkKind.ethernet:
        return '有线';
      case LinkKind.cellular:
        return '移动数据';
      case LinkKind.vpn:
        return 'VPN';
      case LinkKind.other:
        return '其它';
    }
  }
}

/// 一次完整的网络地址扫描结果。
///
/// 这是全 App 关于"我这台手机的地址是什么"的**唯一真相源**：
/// 二维码、主页提示条、诊断页全部从这里取，避免各写一套导致前后不一致。
class LinkSnapshot {
  const LinkSnapshot({required this.links, required this.selected});

  final List<LinkAddress> links;

  /// 用于互传的那个地址。没有可用的就是 null。
  final LinkAddress? selected;

  bool get hasPeerAddress => selected != null;

  /// 本机是不是正在开热点。用于给界面换一句更准确的说明。
  bool get isHostingHotspot =>
      selected?.kind == LinkKind.hotspot &&
      links.any((l) => l.kind == LinkKind.hotspot);

  /// 被排除掉的地址，诊断页用来告诉用户"为什么没选它"。
  List<LinkAddress> get ignored =>
      links.where((l) => l != selected).toList(growable: false);

  static const empty = LinkSnapshot(links: [], selected: null);

  /// 扫描一次。纯 IO，不依赖 Flutter，方便单测。
  static Future<LinkSnapshot> scan() async {
    final List<NetworkInterface> ifaces;
    try {
      ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
    } on Object {
      return empty;
    }

    final links = <LinkAddress>[];
    for (final iface in ifaces) {
      final kind = classify(iface.name);
      for (final addr in iface.addresses) {
        if (addr.isLoopback) continue;
        final ip = addr.address;
        // 169.254.x.x 是链路本地地址，只在没有 DHCP 时出现，对其他设备不可用。
        if (ip.startsWith('169.254.')) continue;
        links.add(LinkAddress(iface: iface.name, address: ip, kind: kind));
      }
    }

    return LinkSnapshot(links: links, selected: _pick(links));
  }

  /// 按"最可能是对方能连上的地址"排序后取第一个。
  ///
  /// 顺序刻意写成显式的比较，而不是给每个网卡打分：
  /// 分数表在遇到没见过的网卡名时容易悄悄退化，显式优先级更好推理。
  /// 测试入口：给定一组地址，返回会被选中的那个。
  static LinkAddress? pickForTest(List<LinkAddress> links) => _pick(links);

  static LinkAddress? _pick(List<LinkAddress> links) {
    // 能用的前提：私有网段 + 不是蜂窝 / VPN。
    final usable = links.where((l) => l.isReachablePeer).toList();
    if (usable.isEmpty) return null;

    int priority(LinkAddress l) {
      switch (l.kind) {
        case LinkKind.wifi:
          return 0;
        case LinkKind.hotspot:
          return 1;
        case LinkKind.ethernet:
          return 2;
        case LinkKind.other:
          return 3;
        case LinkKind.cellular:
        case LinkKind.vpn:
          return 99;
      }
    }

    usable.sort((a, b) {
      final byKind = priority(a).compareTo(priority(b));
      if (byKind != 0) return byKind;
      // 同类网卡有多个地址时，偏好更常见的家庭网段（192.168 优先于 10.x）。
      return _addressPreference(a.address).compareTo(_addressPreference(b.address));
    });
    return usable.first;
  }

  static int _addressPreference(String ip) {
    if (ip.startsWith('192.168.')) return 0;
    if (ip.startsWith('10.')) return 1;
    return 2; // 172.16-31.x
  }

  /// 从网卡名判断角色。
  ///
  /// Android 各家 ROM 命名不统一，这里覆盖了常见写法；认不出来的归到 [LinkKind.other]，
  /// 仍然允许它作为兜底候选（很多厂商的热点网卡就叫不出名字）。
  static LinkKind classify(String name) {
    final n = name.toLowerCase();

    // 蜂窝：rmnet (高通), ccmni (MTK), wwan, pdp, vsnet, seth_*
    if (n.startsWith('rmnet') ||
        n.startsWith('ccmni') ||
        n.startsWith('wwan') ||
        n.startsWith('pdp') ||
        n.startsWith('vsnet') ||
        n.startsWith('seth')) {
      return LinkKind.cellular;
    }

    // VPN / 隧道
    if (n.startsWith('tun') ||
        n.startsWith('tap') ||
        n.startsWith('ppp') ||
        n.startsWith('ipsec') ||
        n.contains('wireguard')) {
      return LinkKind.vpn;
    }

    // 热点：ap0 / ap1 / swlan0 / softap / wlan1 等
    if (n.startsWith('ap') ||
        n.startsWith('swlan') ||
        n.contains('softap') ||
        n.contains('hotspot')) {
      return LinkKind.hotspot;
    }

    // 有线
    if (n.startsWith('eth') || n.startsWith('usb') || n.startsWith('rndis')) {
      return LinkKind.ethernet;
    }

    // Wi-Fi 客户端。注意 wlan1 有可能是热点，交给上面的 ap/swlan 分支先拦，
    // 拦不住的按 Wi-Fi 处理——它至少是私有网段，能连通。
    if (n.startsWith('wlan') || n.contains('wi-fi') || n.contains('wifi')) {
      return LinkKind.wifi;
    }

    return LinkKind.other;
  }

  static bool isPrivateV4(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final a = int.tryParse(parts[0]);
    final b = int.tryParse(parts[1]);
    if (a == null || b == null) return false;

    if (a == 10) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    return false;
  }
}

/// 兼容旧调用：只关心地址字符串的地方用它。
Future<List<String>> localIPv4Addresses() async {
  final snap = await LinkSnapshot.scan();
  return [for (final l in snap.links) l.address];
}

/// 本机**所有** IPv4 地址（含回环、链路本地、VPN、虚拟网卡）。
///
/// 和 [localIPv4Addresses] 的区别在用途：那个回答"别的设备能连上我哪个地址"，
/// 这个回答"这个 IP 是不是我自己"。发现器靠它丢掉自己的回声，所以宁可多收。
///
/// 广播包会被本机绑在发现端口上的接收端收到并回包，于是发送页会把自己列成候选。
Future<Set<String>> allLocalIPv4() async {
  final hosts = <String>{'127.0.0.1'};
  try {
    final ifaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: true,
      includeLinkLocal: true,
    );
    for (final iface in ifaces) {
      for (final addr in iface.addresses) {
        hosts.add(addr.address);
      }
    }
  } on Object {
    // 枚举失败只留回环。宁可漏判一个自己（列表里多一项），
    // 也不能误判对方（对方从列表里消失，用户以为搜不到）。
  }
  return hosts;
}

/// 解析用户手输的目标地址：`1.2.3.4` 或 `1.2.3.4:47821`。
///
/// 返回 null 表示格式不对。IPv6 暂不支持——局域网互传场景用不到，
/// 真要用可以在这个函数里加分支，调用方不用改。
(String, int)? parseHostPort(String raw, {int defaultPort = 47821}) {
  final text = raw.trim();
  if (text.isEmpty) return null;

  final colon = text.lastIndexOf(':');
  if (colon > 0) {
    final host = text.substring(0, colon).trim();
    final port = int.tryParse(text.substring(colon + 1).trim());
    if (host.isEmpty || port == null || port <= 0 || port > 65535) return null;
    return (host, port);
  }

  if (!_ipv4.hasMatch(text)) return null;
  return (text, defaultPort);
}

final _ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');
