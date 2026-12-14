import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'dirs.dart';
import 'discoverability.dart';

/// 手机端的轻量偏好存储。
///
/// 和桌面端同一套思路：只存几个开关和档位，写一个小 JSON 文件，
/// 不引 shared_preferences（那会多一个原生插件）。
///
/// 位置放在应用私有目录下的 `prefs.json`，与索引、暂存同级。
class AppPrefs implements DiscoverabilityPrefs {
  AppPrefs(this.dirs);

  final AppDirs dirs;

  static const _enabledKey = 'discoverable';
  static const _autoOffKey = 'discoverableAutoOff';
  static const _privacyVersionKey = 'privacyAcceptedVersion';
  static const _lastPeerKey = 'lastPeer';

  @override
  Future<DiscoverabilitySettings> load() async {
    final data = await _read();
    final enabled = data[_enabledKey];
    final autoOff = data[_autoOffKey];

    return DiscoverabilitySettings(
      // 默认关：用户主动打开才对外可见。
      enabled: enabled is bool ? enabled : false,
      autoOff: _autoOffFrom(autoOff),
    );
  }

  @override
  Future<void> save({
    required bool enabled,
    required AutoOffOption autoOff,
  }) async {
    final data = await _read();
    data[_enabledKey] = enabled;
    data[_autoOffKey] = autoOff.name;
    await _write(data);
  }

  /// 档位反序列化。认不出来就退回默认档（15 分钟）。
  static AutoOffOption _autoOffFrom(Object? raw) {
    if (raw is String) {
      for (final option in AutoOffOption.values) {
        if (option.name == raw) return option;
      }
    }
    return AutoOffOption.fifteen;
  }

  Future<File> _file() async {
    final base = await dirs.support();
    return File(p.join(base.path, 'prefs.json'));
  }

  /// 用户是否已同意**当前版本**的隐私政策。
  ///
  /// 存的是"同意过的版本号"而不是布尔值：政策正文改了（版本 +1）之后，
  /// 老用户会被要求重新确认，不会静默沿用旧同意。
  Future<bool> privacyAccepted(int currentVersion) async {
    final data = await _read();
    final v = data[_privacyVersionKey];
    return v is int && v >= currentVersion;
  }

  Future<void> acceptPrivacy(int version) async {
    final data = await _read();
    data[_privacyVersionKey] = version;
    await _write(data);
  }

  /// 最近一次成功连上的设备。
  ///
  /// 这是"第二次用不依赖发现"的关键：广播一旦被路由器或 ROM 掐掉，
  /// 用户仍然能从首页一键连回刚才那台。
  Future<LastPeer?> lastPeer() async {
    final data = await _read();
    final raw = data[_lastPeerKey];
    if (raw is Map) {
      final host = raw['host'];
      final port = raw['port'];
      if (host is String && host.isNotEmpty && port is num) {
        return LastPeer(
          host: host,
          port: port.toInt(),
          name: (raw['name'] as String?) ?? host,
        );
      }
    }
    return null;
  }

  Future<void> saveLastPeer({
    required String host,
    required int port,
    required String name,
  }) async {
    final data = await _read();
    data[_lastPeerKey] = <String, Object?>{
      'host': host,
      'port': port,
      'name': name,
      'atMs': DateTime.now().millisecondsSinceEpoch,
    };
    await _write(data);
  }

  Future<Map<String, Object?>> _read() async {
    try {
      final f = await _file();
      if (!await f.exists()) return <String, Object?>{};
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is Map<String, Object?>) return decoded;
    } on Object {
      // 坏文件不该让 App 起不来，当空处理。
    }
    return <String, Object?>{};
  }

  Future<void> _write(Map<String, Object?> data) async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode(data), flush: true);
    } on Object {
      // 写失败只影响"下次启动是否记得"，本次会话已经生效。
    }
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
