import 'dart:async';

import 'package:flutter/services.dart';

/// 与 Windows 原生托盘的桥。
///
/// 为什么自己写：`tray_manager` 0.8.0 走的是 nativeapi 那套新架构，
/// 但 `nativeapi` / `cnativeapi` 都没有可编译的 Windows 原生代码，
/// Flutter 因此没把它注册成 Windows 插件——用了会在运行期直接失败。
/// 托盘本身只需要 Shell_NotifyIcon，几十行 Win32 就够，更可控。
///
/// C++ 侧在 `windows/runner/tray_icon.cpp`。
class TrayBridge {
  TrayBridge._();

  static final TrayBridge instance = TrayBridge._();

  static const _channel = MethodChannel('shiguang/tray');

  /// 用户在托盘菜单点了「可被发现」。
  Stream<void> get onToggleDiscoverable => _toggleController.stream;
  final _toggleController = StreamController<void>.broadcast();

  bool _wired = false;
  bool _supported = false;

  /// 托盘是否真的可用（非 Windows 或原生没起来时为 false）。
  bool get supported => _supported;

  /// 连上原生通道。启动时调一次。
  Future<void> init() async {
    if (_wired) return;
    _wired = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onToggleDiscoverable') {
        _toggleController.add(null);
      }
      return null;
    });

    try {
      final ok = await _channel.invokeMethod<bool>('isSupported');
      _supported = ok ?? false;
    } on Object {
      // 非 Windows 平台或原生没接上：静默降级，不影响其它功能。
      _supported = false;
    }
  }

  /// 同步托盘菜单里「可被发现」的勾选状态。
  Future<void> setDiscoverable(bool value) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('setDiscoverable', value);
    } on Object {
      // 失败只影响菜单勾选显示，不影响实际行为。
    }
  }

  /// 更新悬停提示。要让用户一眼看出程序还在跑、当前是什么状态。
  Future<void> setTooltip(String text) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('setTooltip', text);
    } on Object {
      // 同上。
    }
  }

  /// 把主窗口叫回前台。
  Future<void> showWindow() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('show');
    } on Object {
      // 同上。
    }
  }

  void dispose() {
    _toggleController.close();
  }
}
