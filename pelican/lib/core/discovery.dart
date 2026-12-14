import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

import 'multicast_lock.dart';
import 'net_links.dart';
import 'protocol.dart';

/// 局域网里被发现的一台设备。
///
/// 这是"可以发过去"的候选。注意它**不包含配对码**：
/// 广播只暴露身份，真正的授权在连接之后由对方弹窗确认。
class DiscoveredPeer {
  DiscoveredPeer({
    required this.name,
    required this.host,
    required this.port,
    required this.fingerprint,
    required this.lastSeen,
  });

  final String name;
  final String host;
  final int port;
  final String fingerprint;
  DateTime lastSeen;

  /// 去重用的稳定标识。同一台设备重连后 IP 可能变，但端口+指纹组合相对稳定。
  String get key => '$host:$port';

  bool get isStale =>
      DateTime.now().difference(lastSeen) > const Duration(seconds: 12);

  DiscoveredPeer touch() => DiscoveredPeer(
        name: name,
        host: host,
        port: port,
        fingerprint: fingerprint,
        lastSeen: DateTime.now(),
      );
}

/// 发送端的设备发现器。
///
/// 工作方式：向广播地址发一个探测包，局域网内**打开了「可被发现」**的 App 会回包。
/// 只发现了就会出现在列表里，不代表已经建立连接。
///
/// 什么时候能被发现（v0.5.8 起）：
///   * 手机端：应用在前台 **且** 用户打开了「可被发现」（默认关）；
///   * 电脑端：进程活着（含窗口藏进托盘）**且** 打开了「可被发现」。
///
/// 注意这与"能不能收文件"是两件事：扫码配对走 TCP，不受这个开关影响。
///
/// 仍存在的限制（刻意接受）：
///   * 路由器若开启客户端隔离（AP Isolation），广播到不了对方，
///     此时列表为空，用户应回退到扫码。这里不尝试绕过。
class PeerDiscovery {
  PeerDiscovery({
    this.probeInterval = const Duration(seconds: 2),
    Future<Set<String>> Function()? selfAddressLoader,
    this.testTargets,
  }) : _loadSelfAddresses = selfAddressLoader ?? allLocalIPv4;

  final Duration probeInterval;

  /// 用来判断"这条回应是不是我自己的回声"。默认查真实网卡，测试可注入。
  final Future<Set<String>> Function() _loadSelfAddresses;

  /// **仅供测试**：把探测包直接发到这些地址，跳过广播。
  ///
  /// 广播在单机上不可控（能不能收到取决于系统是否回环广播包），
  /// 所以自过滤的行为只能在"探测包直达本机端口"的条件下稳定验证。
  final List<(InternetAddress, int)>? testTargets;

  RawDatagramSocket? _socket;
  Timer? _probeTimer;
  bool _running = false;

  final _peers = <String, DiscoveredPeer>{};
  final _controller = StreamController<List<DiscoveredPeer>>.broadcast();

  /// 设备列表变化。每次探测周期结束后推一次（按存活时间排序）。
  Stream<List<DiscoveredPeer>> get peers => _controller.stream;

  List<DiscoveredPeer> get current => _sorted();

  bool get isRunning => _running;

  Future<void> start() async {
    if (_running) return;
    _running = true;

    // 收广播/组播前必须持锁，否则很多 ROM 一个包都不给。
    await MulticastLock.acquire();

    try {
      // 绑定到 0（系统分配端口）而不是固定端口：发送端只收回应包，
      // 不需要一个众所周知的端口，固定端口反而会和另一台机器的接收端冲突。
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      _socket = socket;

      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = socket.receive();
        if (dg == null) return;
        _handleReply(dg);
      });
    } on Object {
      _running = false;
      await MulticastLock.release();
      return;
    }

    // 再开一个绑在发现端口上的 socket，专门收对端的「我在这」组播宣告。
    // 绑不上（例如本机接收端已经占着这个端口）不影响主流程，退化为纯探测。
    await _bindAnnounceSocket();

    // 先把本机地址拿到，再发第一个探测包。
    // 否则第一轮广播的回声可能抢在地址表就绪之前进来。
    await _refreshSelfAddresses();

    _probe();
    _probeTimer = Timer.periodic(probeInterval, (_) => _probe());
    _publish();
  }

  RawDatagramSocket? _announce;

  /// 监听发现端口上的组播宣告，等价于"对方主动喊了一声我在这"。
  Future<void> _bindAnnounceSocket() async {
    try {
      final s = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        Proto.discoveryPort,
        reuseAddress: true,
      );
      s.broadcastEnabled = true;
      s.multicastLoopback = false;
      try {
        s.joinMulticast(InternetAddress(Proto.discoveryGroup));
      } on Object catch (e) {
        // 加入组播组失败不致命：仍能靠探测包的单播回应发现设备。
        debugPrint('[Ferry] joinMulticast failed: $e');
      }
      s.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = s.receive();
        if (dg == null) return;
        _handleReply(dg);
      });
      _announce = s;
    } on Object catch (e) {
      debugPrint('[Ferry] announce socket bind failed: $e');
    }
  }

  void _probe() {
    final socket = _socket;
    if (socket == null) return;

    // 换网 / 插拔网卡后地址会变，隔一段时间重新读一次。
    if (DateTime.now().difference(_selfAddressesAt) >
        const Duration(seconds: 10)) {
      unawaited(_refreshSelfAddresses());
    }

    final payload = utf8.encode(jsonEncode({
      'pelican': 'discover',
      'v': Proto.version,
    }));

    // 同时发限广播和全网广播：
    // 有的路由器只放行其中一种，两个都发成本很低。
    final targets = testTargets ??
        <(InternetAddress, int)>[
          (InternetAddress('255.255.255.255'), Proto.discoveryPort),
          // 组播：比广播更抗 ROM 的省电过滤，LocalSend 也是靠它。
          (InternetAddress(Proto.discoveryGroup), Proto.discoveryPort),
        ];
    if (testTargets == null) {
      final subnet = _subnetBroadcast();
      if (subnet != null) {
        targets.add((subnet, Proto.discoveryPort));
      }
    }

    for (final (addr, port) in targets) {
      try {
        socket.send(payload, addr, port);
      } on Object {
        // 单个目标失败不影响其他的。
      }
    }

    // 顺手清掉长时间没回应的设备，避免列表里挂着已经关掉的 App。
    final before = _peers.length;
    _peers.removeWhere((_, peer) => peer.isStale);
    if (_peers.length != before) _publish();
  }

  /// 按当前 Wi-Fi 地址推算 /24 子网广播地址。
  ///
  /// 有些路由器会丢弃 255.255.255.255，但接受子网定向广播。
  InternetAddress? _subnetBroadcast() {
    final snap = _lastLink;
    final selected = snap?.selected;
    if (selected == null) return null;
    final parts = selected.address.split('.');
    if (parts.length != 4) return null;
    return InternetAddress('${parts[0]}.${parts[1]}.${parts[2]}.255');
  }

  /// 由外部在 start 前注入当前网络快照，避免这里再引一次异步依赖。
  void setLink(LinkSnapshot? link) => _lastLink = link;

  LinkSnapshot? _lastLink;

  /// 本机自己的 IPv4 地址（含回环）。命中它的回应一律丢弃。
  Set<String> _selfAddresses = const {'127.0.0.1'};

  DateTime _selfAddressesAt = DateTime.fromMillisecondsSinceEpoch(0);

  bool _refreshingSelf = false;

  Future<void> _refreshSelfAddresses() async {
    if (_refreshingSelf) return;
    _refreshingSelf = true;
    try {
      _selfAddresses = await _loadSelfAddresses();
    } on Object {
      // 枚举网卡失败时保留上一次的结果。
      // 绝不能退回空集：那会让"自己"重新出现在列表里。
    } finally {
      _selfAddressesAt = DateTime.now();
      _refreshingSelf = false;
    }
  }

  /// 这条回应是不是本机自己发的。
  ///
  /// 必须按 IP 判，不能只看端口或名字：广播包会被本机绑在发现端口上的
  /// 接收端收到并回包（同机开两个实例时尤其明显），
  /// 于是发送页会把自己列成候选。
  bool _isSelfAddress(String host) {
    if (host == 'localhost') return true;
    return _selfAddresses.contains(host);
  }

  void _handleReply(Datagram dg) {
    final text = utf8.decode(dg.data, allowMalformed: true);
    if (!text.contains('"pelican":"here"')) return;

    Map<String, Object?>? msg;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) msg = decoded.cast<String, Object?>();
    } on Object {
      return;
    }
    if (msg == null) return;

    final name = (msg['n'] as String?)?.trim();
    final port = (msg['p'] as num?)?.toInt();
    if (name == null || name.isEmpty || port == null) return;

    final host = dg.address.address;
    if (_isSelfAddress(host)) return;
    final fp = (msg['f'] as String?) ?? '';
    final key = '$host:$port';

    final existing = _peers[key];
    if (existing != null) {
      existing.lastSeen = DateTime.now();
    } else {
      _peers[key] = DiscoveredPeer(
        name: name,
        host: host,
        port: port,
        fingerprint: fp,
        lastSeen: DateTime.now(),
      );
      _publish();
    }
  }

  List<DiscoveredPeer> _sorted() {
    final list = _peers.values.where((p) => !p.isStale).toList();
    list.sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  void _publish() {
    if (!_controller.isClosed) _controller.add(_sorted());
  }

  Future<void> stop() async {
    _probeTimer?.cancel();
    _probeTimer = null;
    _socket?.close();
    _socket = null;
    _announce?.close();
    _announce = null;
    _running = false;
    _peers.clear();
    _publish();
    await MulticastLock.release();
  }

  Future<void> dispose() async {
    await stop();
    await _controller.close();
  }
}


