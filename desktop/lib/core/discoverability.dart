import 'dart:async';

import 'package:flutter/foundation.dart';

import 'receiver.dart';
import 'tray_bridge.dart';

/// 「可被发现」的三档自动关闭时长。
///
/// 和手机端保持同一套档位与默认值，避免两端行为不一致。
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

  final int? minutes;
  final String label;
}

/// 电脑端的「可被发现」状态机。
///
/// 与手机端最大的差别：**没有前台判定**。
/// 电脑端窗口关掉之后只是藏进托盘，进程和 Dart 引擎都还活着，
/// 监听也继续跑，所以只要开关开着就一直可被发现。
class Discoverability extends ChangeNotifier {
  Discoverability({
    required this.prefs,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final DiscoverabilityPrefs prefs;
  final DateTime Function() _now;

  static Discoverability? instance;

  bool _enabled = false;
  AutoOffOption _autoOff = AutoOffOption.fifteen;
  DateTime? _expiresAt;
  Timer? _ticker;

  bool get enabled => _enabled;
  AutoOffOption get autoOff => _autoOff;

  /// 是否在回应 UDP 探测包。
  bool get isResponding {
    if (!_enabled) return false;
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

  Future<void> load() async {
    final saved = await prefs.load();
    _enabled = saved.enabled;
    _autoOff = saved.autoOff;
    // 不沿用上次的过期时间：重启后按新的一轮算，
    // 否则会出现"刚打开就立刻自动关"。
    _expiresAt = _enabled ? _deadlineFor(_autoOff) : null;
    _ensureTicker();
    notifyListeners();
    _apply();
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    _expiresAt = value ? _deadlineFor(_autoOff) : null;
    _ensureTicker();
    notifyListeners();
    await prefs.save(enabled: _enabled, autoOff: _autoOff);
    _apply();
  }

  Future<void> toggle() => setEnabled(!_enabled);

  Future<void> setAutoOff(AutoOffOption option) async {
    _autoOff = option;
    if (_enabled) _expiresAt = _deadlineFor(option);
    _ensureTicker();
    notifyListeners();
    await prefs.save(enabled: _enabled, autoOff: _autoOff);
    _apply();
  }

  DateTime? _deadlineFor(AutoOffOption option) {
    final minutes = option.minutes;
    if (minutes == null) return null;
    return _now().add(Duration(minutes: minutes));
  }

  void _ensureTicker() {
    final needed = _enabled && _expiresAt != null;
    if (needed && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        final exp = _expiresAt;
        if (exp != null && !_now().isBefore(exp)) {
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

  /// 把状态同步给接收引擎和托盘。
  void _apply() {
    ReceiveEngine.instance.setDiscoverable(isResponding);
    unawaited(TrayBridge.instance.setDiscoverable(_enabled));
    unawaited(TrayBridge.instance.setTooltip(_tooltip()));
  }

  /// 托盘悬停提示：写清当前状态，避免用户忘了它还在跑。
  String _tooltip() {
    if (!_enabled) return 'Ferry · 可被发现（已关闭）';
    final left = remaining;
    if (left == null) return 'Ferry · 正在等待接收';
    return 'Ferry · 正在等待接收（剩余 ${left.inMinutes} 分钟）';
  }

  /// 测试用：直接取托盘提示文案，不依赖真实托盘。
  @visibleForTesting
  String debugTooltip() => _tooltip();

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
