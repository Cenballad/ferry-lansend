import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState, ChangeNotifier;

import 'receiver.dart';

/// 「可被发现」的三档自动关闭时长。
enum AutoOffOption {
  /// 15 分钟后自动关（默认）。
  fifteen(minutes: 15, label: '15 分钟'),

  /// 30 分钟后自动关。
  ///
  /// 文案写成「30 分钟」而不是「半小时」：和「15 分钟」并排时要同一种量纲，
  /// 一个是数字、一个是口语词，扫一眼会以为两档差别不大。
  thirty(minutes: 30, label: '30 分钟'),

  /// 永久开启，直到用户手动关掉。
  ///
  /// 文案用「永久开启」而不是「不自动关」：它和这一行的标签「自动关闭」并排出现，
  /// 「自动关闭 不自动关」双重否定读着别扭；「自动关闭 永久开启」一眼就懂。
  never(minutes: null, label: '永久开启');

  const AutoOffOption({required this.minutes, required this.label});

  /// 分钟数；null 表示不自动关。
  final int? minutes;
  final String label;
}

/// 「可被发现」状态机。
///
/// 这个开关**只管一件事**：收到 UDP 探测包时回不回应。
///
/// 它刻意**不碰 TCP 监听**——扫码配对和直连走的是 47821 那条 TCP 连接，
/// 跟这里的 UDP 探测是两条独立的路。所以关掉开关之后：
///   * 对方**搜不到**你（不发回应）；
///   * 但对方**扫你的码照样能连上**，因为配对验证走的是 token + TCP。
///
/// 这样做的好处是"关掉"只降低曝光度，不会让用户以为"关了就不能收文件"。
class Discoverability extends ChangeNotifier {
  Discoverability({
    required this.prefs,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final DiscoverabilityPrefs prefs;
  final DateTime Function() _now;

  /// 全局单例。界面（首页开关）和生命周期都从这里取同一个实例。
  static Discoverability? instance;

  bool _enabled = false;
  AutoOffOption _autoOff = AutoOffOption.fifteen;
  DateTime? _expiresAt;
  bool _appInForeground = true;
  Timer? _ticker;

  /// 开关是否处于打开状态（用户意图）。
  bool get enabled => _enabled;

  /// 自动关闭档位。
  AutoOffOption get autoOff => _autoOff;

  /// 应用是否在前台。
  bool get appInForeground => _appInForeground;

  /// 是否**实际**在回应探测包。
  ///
  /// 三个条件都满足才算：用户开着、应用在前台、还没到自动关闭时间。
  bool get isResponding {
    if (!_enabled) return false;
    if (!_appInForeground) return false;
    final exp = _expiresAt;
    if (exp != null && !_now().isBefore(exp)) return false;
    return true;
  }

  /// 距离自动关闭还剩多久；不自动关时为 null。
  Duration? get remaining {
    if (!_enabled) return null;
    final exp = _expiresAt;
    if (exp == null) return null;
    final left = exp.difference(_now());
    return left.isNegative ? Duration.zero : left;
  }

  /// 读一次持久化设置。启动时调一次即可。
  Future<void> load() async {
    final saved = await prefs.load();
    _enabled = saved.enabled;
    _autoOff = saved.autoOff;
    // 上次留下的过期时间不跨会话保留：重启后按新的一轮算，
    // 否则会出现"刚打开就立刻自动关"的怪现象。
    _expiresAt = _enabled ? _deadlineFor(_autoOff) : null;
    _ensureTicker();
    notifyListeners();
    // **必须同步给接收引擎**：早先这里漏了这一步，导致冷启动后界面显示
    // "正在被附近设备发现"，而引擎里的标志还是 false —— 一个探测包都不回，
    // 表现就是"怎么都搜不到，手动开关一下就好了"（三端都中招）。
    applyNow();
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    _expiresAt = value ? _deadlineFor(_autoOff) : null;
    _ensureTicker();
    notifyListeners();
    await prefs.save(enabled: _enabled, autoOff: _autoOff);
    applyNow();
  }

  Future<void> setAutoOff(AutoOffOption option) async {
    _autoOff = option;
    // 换档时按新的时长重新计算，从"现在"起算。
    if (_enabled) _expiresAt = _deadlineFor(option);
    _ensureTicker();
    notifyListeners();
    await prefs.save(enabled: _enabled, autoOff: _autoOff);
    applyNow();
  }

  /// 应用前后台变化。
  ///
  /// 只认 [AppLifecycleState.paused] 与 [AppLifecycleState.resumed] 两种状态，
  /// **其余状态一律不改判定**。
  ///
  /// 这样防御的原因：Android 在弹权限框、拉通知栏、来电浮层时都会发
  /// `inactive`。如果把它当成"进后台"，就会出现"弹个框就搜不到自己了"
  /// 这种很难复现的怪行为。调用方（main.dart）虽然也做了过滤，
  /// 但这里再挡一层，避免以后有人直接调这个方法时踩坑。
  void setLifecycle(AppLifecycleState state) {
    final bool? foreground = switch (state) {
      AppLifecycleState.resumed => true,
      AppLifecycleState.paused => false,
      // inactive / detached / hidden 都不动状态。
      _ => null,
    };
    if (foreground == null) return;
    if (foreground == _appInForeground) return;
    _appInForeground = foreground;
    notifyListeners();
    applyNow();
  }

  DateTime? _deadlineFor(AutoOffOption option) {
    final minutes = option.minutes;
    if (minutes == null) return null;
    return _now().add(Duration(minutes: minutes));
  }

  /// 计时器只在需要时跑：开着且有自动关闭档位时。
  ///
  /// 注意这个计时**在后台也继续走**——自动关闭的目的就是限制暴露时长，
  /// 如果切后台就暂停，那"锁屏放着不管"反而变成永久暴露了。
  void _ensureTicker() {
    final needed = _enabled && _expiresAt != null;
    if (needed && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        final exp = _expiresAt;
        if (exp != null && !_now().isBefore(exp)) {
          // 到点自动关。这里不写盘：下次启动仍按"开着"算，
          // 由用户重新决定，避免"上次自动关了这次还是关的"被误当成故障。
          _enabled = false;
          _expiresAt = null;
          _ensureTicker();
        }
        notifyListeners();
      });
    } else if (!needed) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  /// 把当前状态同步给接收引擎。
  ///
  /// 公开是为了让启动流程在 [load] 之后、以及引擎就绪后再确认一次。
  void applyNow() => ReceiveEngine.instance.setDiscoverable(isResponding);

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }
}

/// 一条可发现性设置。
class DiscoverabilitySettings {
  const DiscoverabilitySettings({required this.enabled, required this.autoOff});

  final bool enabled;
  final AutoOffOption autoOff;
}

/// 设置持久化的抽象，方便测试替换。
abstract class DiscoverabilityPrefs {
  Future<DiscoverabilitySettings> load();

  Future<void> save({
    required bool enabled,
    required AutoOffOption autoOff,
  });
}
