import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'dirs_desktop.dart';
import 'discoverability.dart';

/// 桌面端的轻量偏好存储。
///
/// 为什么不引 shared_preferences：项目只需要记住几个开关和一条路径，
/// 为它多加一个带原生实现的插件，会让 Windows 构建多一个要 CMake
/// 参与编译的依赖，收益不划算。直接写一个 JSON 文件更可控，
/// 用户也能自己打开看、删掉重置。
///
/// 位置固定在 `%APPDATA%\Ferry\prefs.json`。
/// **不能**放在接收目录里：接收目录现在可以改，一旦跟着走，
/// 改完就找不到「路径保存在哪」这条配置了。
class DesktopPrefs {
  DesktopPrefs._(this._file, this._data);

  final File _file;
  final Map<String, Object?> _data;

  /// 用户点过「知道」后，首页的防火墙提示不再显示。
  static const kFirewallTipDismissed = 'firewallTipDismissed';

  /// 最近一次成功连上的设备（JSON 串）。
  static const kLastPeer = 'lastPeer';

  /// 最近一次成功连上的设备，用于发送页「上次的设备」一键重连。
  LastPeer? lastPeer() {
    final raw = getString(kLastPeer);
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw);
      if (m is Map) {
        final host = m['host'];
        final port = m['port'];
        if (host is String && host.isNotEmpty && port is num) {
          return LastPeer(
            host: host,
            port: port.toInt(),
            name: (m['name'] as String?) ?? host,
          );
        }
      }
    } on Object {
      // 坏数据当没有。
    }
    return null;
  }

  Future<void> saveLastPeer({
    required String host,
    required int port,
    required String name,
  }) =>
      setString(
        kLastPeer,
        jsonEncode(<String, Object?>{'host': host, 'port': port, 'name': name}),
      );

  static Future<DesktopPrefs> load() async {
    final file = await DesktopPaths.prefsFile();
    return loadIn(p.dirname(file.path));
  }

  /// 从指定目录加载。
  ///
  /// 单独暴露出来是为了让测试能在临时目录里跑，不去碰用户真实的
  /// 下载目录；生产代码只走上面的 [load]。
  static Future<DesktopPrefs> loadIn(String dirPath) async {
    final file = File(p.join(dirPath, 'prefs.json'));

    var data = <String, Object?>{};
    try {
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, Object?>) data = decoded;
      }
    } on Object {
      // 读不出来就当没有偏好：不能让一个坏文件把首页搞崩。
      data = <String, Object?>{};
    }
    return DesktopPrefs._(file, data);
  }

  bool getBool(String key, {bool fallback = false}) {
    final v = _data[key];
    return v is bool ? v : fallback;
  }

  String? getString(String key) {
    final v = _data[key];
    return v is String && v.isNotEmpty ? v : null;
  }

  Future<void> setBool(String key, bool value) => _write(key, value);

  Future<void> setString(String key, String value) => _write(key, value);

  Future<void> _write(String key, Object? value) async {
    if (value == null) {
      _data.remove(key);
    } else {
      _data[key] = value;
    }
    try {
      await _file.writeAsString(jsonEncode(_data), flush: true);
    } on Object {
      // 写失败只影响记忆性，下次启动会再提示一遍，不影响功能。
    }
  }
}

/// 把 [DesktopPrefs] 接到「可被发现」的持久化接口上。
///
/// 单独做一层适配而不是让 DesktopPrefs 直接实现接口，是因为那个类
/// 已经是"每次 load 出一个实例"的形态；这里每次读写都重新 load，
/// 避免长期持有一个可能过期的内存副本。
class DiscoverabilityPrefsAdapter implements DiscoverabilityPrefs {
  const DiscoverabilityPrefsAdapter();

  static const _enabledKey = 'discoverable';
  static const _autoOffKey = 'discoverableAutoOff';

  @override
  Future<DiscoverabilitySettings> load() async {
    final prefs = await DesktopPrefs.load();
    final raw = prefs.getString(_autoOffKey);

    return DiscoverabilitySettings(
      // 默认关：用户主动打开才对外可见。
      enabled: prefs.getBool(_enabledKey),
      autoOff: _autoOffFrom(raw),
    );
  }

  @override
  Future<void> save({
    required bool enabled,
    required AutoOffOption autoOff,
  }) async {
    final prefs = await DesktopPrefs.load();
    await prefs.setBool(_enabledKey, enabled);
    await prefs.setString(_autoOffKey, autoOff.name);
  }

  /// 档位反序列化。认不出来就退回默认档（15 分钟）。
  static AutoOffOption _autoOffFrom(String? raw) {
    if (raw != null) {
      for (final option in AutoOffOption.values) {
        if (option.name == raw) return option;
      }
    }
    return AutoOffOption.fifteen;
  }
}

/// 最近一次成功连上的对端。
class LastPeer {
  const LastPeer({
    required this.host,
    required this.port,
    required this.name,
  });

  final String host;
  final int port;
  final String name;
}
