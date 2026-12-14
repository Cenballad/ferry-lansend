import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 安卓侧的「多播锁」。
///
/// 为什么必须有它：Android 为了省电，会把发往本机的**广播/组播包**默认过滤掉。
/// 现象极具迷惑性——单播 TCP 完全正常，但 UDP 广播一个都收不到，设备列表永远空。
/// 系统要求 App 显式持有 `WifiManager.MulticastLock` 才会放行。
///
/// 只在安卓上生效；其它平台以及测试环境里是空操作。
class MulticastLock {
  MulticastLock._();

  static const _channel = MethodChannel('com.ember.relay/multicast');

  /// 引用计数：发现器与接收引擎可能同时要求持有，只在实际拿到/放下时跨平台调用。
  static int _depth = 0;

  static bool get isHeld => _depth > 0;

  static Future<void> acquire() async {
    if (!Platform.isAndroid) return;
    _depth++;
    if (_depth > 1) return;
    try {
      await _channel.invokeMethod<void>('acquire');
    } on Object catch (e) {
      // 拿不到锁不该让发现功能整个崩掉：退化成"可能收不到广播"，
      // 扫码路径仍然可用。这里只留日志。
      debugPrint('[Ferry] MulticastLock.acquire failed: $e');
    }
  }

  static Future<void> release() async {
    if (!Platform.isAndroid) return;
    if (_depth == 0) return;
    _depth--;
    if (_depth > 0) return;
    try {
      await _channel.invokeMethod<void>('release');
    } on Object catch (e) {
      debugPrint('[Ferry] MulticastLock.release failed: $e');
    }
  }

  /// 仅供测试：把计数复位，避免用例之间互相影响。
  @visibleForTesting
  static void resetForTest() => _depth = 0;
}
