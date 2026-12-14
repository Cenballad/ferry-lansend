import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

/// 本机对外展示的名字。
///
/// 目标是"在对方的设备列表里能认出这是谁"，而不是精确的型号数据库。
/// 因此逐级降级：能拿到品牌+型号就用，拿不到就用主机名，最后才用一个通用名。
class DeviceName {
  const DeviceName._();

  static String? _cached;

  /// 读取一次并缓存。设备名在一次运行内不会变，没必要反复查。
  static Future<String> resolve() async {
    if (_cached != null) return _cached!;
    _cached = await _resolve();
    return _cached!;
  }

  static Future<String> _resolve() async {
    if (kIsWeb) return '我的设备';

    try {
      final info = DeviceInfoPlugin();

      if (Platform.isAndroid) {
        final android = await info.androidInfo;
        final name = _format(android.brand, android.model);
        if (name != null) return name;
      } else if (Platform.isIOS) {
        final ios = await info.iosInfo;
        final name = ios.name;
        if (name.trim().isNotEmpty && name.trim().toLowerCase() != 'iphone') {
          return name.trim();
        }
        return 'iPhone';
      } else if (Platform.isWindows) {
        // 桌面上用电脑名（如 DESKTOP-ABC123），比型号更容易辨认。
        final win = await info.windowsInfo;
        final name = win.computerName.trim();
        if (name.isNotEmpty) return name;
      } else {
        return Platform.localHostname;
      }
    } on Object {
      // 插件不可用（比如某些定制 ROM 上），继续往下降级。
    }

    // 兜底：Android 的 localhostname 通常就是设备名。
    try {
      final host = Platform.localHostname;
      if (host.isNotEmpty && host.toLowerCase() != 'localhost') return host;
    } on Object {
      // ignore
    }

    return '我的手机';
  }

  /// 把 `Xiaomi` + `Redmi K60` 拼成 `Xiaomi K60`。
  ///
  /// 厂商的 model 字段常常已经带了品牌前缀，直接拼会得到
  /// "Xiaomi Xiaomi 12" 这种重复，所以要去重。
  static String? _format(String brand, String model) {
    String tidy(String s) => s.trim();
    final b = tidy(brand);
    final m = tidy(model);

    if (m.isEmpty) return b.isEmpty ? null : b;
    if (b.isEmpty) return m;

    // model 已经以品牌开头（大小写不敏感）就不再重复。
    if (m.toLowerCase().startsWith(b.toLowerCase())) {
      return _capitalize(m);
    }
    // 反过来 brand 是 model 的前缀片段也就算了。
    if (m.length > b.length && m.toLowerCase().contains(b.toLowerCase())) {
      return _capitalize(m);
    }
    return _capitalize('$b $m');
  }

  static String _capitalize(String s) {
    if (s.isEmpty) return s;
    return s[0].toUpperCase() + s.substring(1);
  }

  /// 测试用：清掉缓存。
  @visibleForTesting
  static void resetCache() => _cached = null;

  /// 暴露给测试的格式化入口。
  @visibleForTesting
  static String? formatForTest(String brand, String model) => _format(brand, model);
}
