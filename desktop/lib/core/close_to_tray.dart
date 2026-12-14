import 'dart:async';

import 'package:window_manager/window_manager.dart';

import 'tray_bridge.dart';

/// 拦截窗口关闭：点 X 不退出，改成藏进托盘。
///
/// 这是托盘常驻能成立的关键——窗口只是隐藏，Dart 引擎继续跑，
/// 监听也继续，所以对方还能搜到本机。真正退出走托盘菜单的「退出」。
///
/// 原生侧（windows/runner/flutter_window.cpp）也拦了 WM_CLOSE 做同样的判断；
/// 这里再拦一层是因为 window_manager 会在 Dart 侧先收到关闭事件。
class CloseToTrayGuard with WindowListener {
  CloseToTrayGuard._();

  static final CloseToTrayGuard instance = CloseToTrayGuard._();

  bool _wired = false;

  /// 用户第一次藏进托盘时是否已提示过。
  ///
  /// 只提示一次：反复弹同样的提示会烦人，但完全不提示又会让用户
  /// 以为程序已经退出了。
  bool _hinted = false;

  void wire() {
    if (_wired) return;
    _wired = true;
    windowManager.addListener(this);
  }

  /// 首次藏进托盘时的提示文案。
  ///
  /// 要让用户知道两件事：程序还在跑（所以还能被搜到）、怎么真正退出。
  static const firstHideHint = 'Ferry已最小化到托盘，仍在等待接收。'
      '右键托盘图标可以退出。';

  bool get hinted => _hinted;

  void markHinted() => _hinted = true;

  @override
  void onWindowClose() {
    // 托盘不可用（比如非 Windows）时不要拦，否则窗口关不掉。
    if (!TrayBridge.instance.supported) {
      unawaited(windowManager.destroy());
      return;
    }
    unawaited(windowManager.hide());
  }
}

/// 启动时把「关闭即隐藏」的拦截挂上。
Future<void> installCloseToTray() async {
  CloseToTrayGuard.instance.wire();
}
