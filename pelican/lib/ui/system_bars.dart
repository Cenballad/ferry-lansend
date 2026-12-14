import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 系统栏（状态栏 / 手势条）适配。
///
/// 这个 App 的 targetSdk 是 36，而 Android 15 (API 35) 起系统**强制** edge-to-edge：
/// 设置了 targetSdk 35+ 的应用无法再让系统帮忙留出状态栏和导航栏的空间，
/// 窗口一定会铺满整个屏幕。所以必须自己处理三件事：
///
///   1. 顶部留出状态栏高度，否则标题会压到时间和信号图标下面；
///   2. 底部留出导航区（手势条 / 三大金刚键）高度，否则按钮会被手势条盖住；
///   3. 设置系统栏图标亮度，否则浅色背景上会出现「白字白底」看不见。
///
/// 这里用 `SystemUiOverlayStyle` + `MediaQuery.padding` 的组合，
/// 而不是写死像素值——刘海屏、挖孔屏、折叠屏的 padding 都不一样。
class SystemBars {
  const SystemBars._();

  /// 浅色背景（默认）。深色图标。
  static const light = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.dark,
    systemNavigationBarDividerColor: Colors.transparent,
  );

  /// 深色背景（例如扫码页）。浅色图标。
  static const dark = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarDividerColor: Colors.transparent,
  );

  /// 在 build 里调用，按当前主题把系统栏图标调成对比色。
  static void apply(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    SystemChrome.setSystemUIOverlayStyle(isDark ? dark : light);
  }

  /// 状态栏高度。用 MediaQuery 而不是常量，兼容刘海和挖孔。
  static double topInset(BuildContext context) =>
      MediaQuery.paddingOf(context).top;

  /// 底部安全区（手势条 / 虚拟导航键）高度。
  ///
  /// 用 viewPadding 而不是 padding：键盘弹出时 padding.bottom 会变成键盘高度，
  /// 拿它当导航栏高度会把布局顶飞。viewPadding 反映的是屏幕固有的遮挡区域。
  static double bottomInset(BuildContext context) =>
      MediaQuery.viewPaddingOf(context).bottom;
}

extension SystemBarsOnContext on BuildContext {
  double get statusBarHeight => SystemBars.topInset(this);
  double get navBarHeight => SystemBars.bottomInset(this);
}
