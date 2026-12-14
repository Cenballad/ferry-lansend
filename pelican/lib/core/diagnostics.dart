import 'dart:io';

import 'net_links.dart';

/// 单机可观测的运行环境快照。
///
/// 没有 adb 的情况下，这张表就是唯一的"眼睛"：用户截图发过来，
/// 我就能判断是权限没给、端口被占、还是根本不在 Wi-Fi 上。
///
/// 网络部分**不自己算地址**，直接复用 [LinkSnapshot]，
/// 保证诊断页、主页提示条、二维码三处永远说的是同一个地址。
class Diagnostics {
  Diagnostics._();

  static Future<DiagnosticsSnapshot> collect() async {
    final link = await LinkSnapshot.scan();

    var portFree = false;
    String? portError;
    try {
      // 必须带 shared:true：接收引擎通常已经占着 47821，
      // 不带的话这里必然抛 "shared flag ... needs to be 'true'"，诊断页会误报"端口不可用"。
      final socket = await ServerSocket.bind(
        InternetAddress.anyIPv4,
        47821,
        shared: true,
      );
      portFree = true;
      await socket.close();
    } on SocketException catch (e) {
      portError = e.osError?.message ?? e.message;
    } on Object catch (e) {
      portError = e.toString();
    }

    return DiagnosticsSnapshot(
      platform: Platform.operatingSystem,
      osVersion: Platform.operatingSystemVersion,
      locale: Platform.localeName,
      hostname: Platform.localHostname,
      cpuCores: Platform.numberOfProcessors,
      link: link,
      portFree: portFree,
      portError: portError,
    );
  }
}

class DiagnosticsSnapshot {
  const DiagnosticsSnapshot({
    required this.platform,
    required this.osVersion,
    required this.locale,
    required this.hostname,
    required this.cpuCores,
    required this.link,
    required this.portFree,
    required this.portError,
  });

  final String platform;
  final String osVersion;
  final String locale;
  final String hostname;
  final int cpuCores;
  final LinkSnapshot link;
  final bool portFree;
  final String? portError;

  String get primaryIp => link.selected?.address ?? '无';

  /// 是否具备互传条件。判据是"选中了一个 Wi-Fi / 热点级别的私有地址"，
  /// 而不是"有任意私网地址"——蜂窝网的 10.x 也会被当成私网，那样会误报。
  bool get onLan => link.hasPeerAddress;

  LinkAddress? get selected => link.selected;
}
