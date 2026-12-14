import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';

import 'package:ferry/core/discoverability.dart';
import 'package:ferry/core/receiver.dart';

/// 「可被发现」开关的状态机。
///
/// 用户要求：
///   * 默认关；
///   * 关闭只停"被搜到"，**不影响扫码配对**；
///   * 三档自动关闭（15 分钟 / 30 分钟 / 永久开启），默认 15 分钟；
///   * 手机切后台时钟继续走；
///   * 只有前台才真正回应探测。
void main() {
  late _FakePrefs prefs;
  late DateTime now;

  Discoverability build() => Discoverability(
        prefs: prefs,
        clock: () => now,
      );

  setUp(() {
    prefs = _FakePrefs();
    now = DateTime(2026, 10, 19, 12, 0, 0);
  });

  group('默认值', () {
    test('首次使用默认关闭', () async {
      final d = build();
      await d.load();
      expect(d.enabled, isFalse);
      expect(d.isResponding, isFalse,
          reason: '默认关意味着不回应探测，别人搜不到');
    });

    test('默认档位是 15 分钟', () async {
      final d = build();
      await d.load();
      expect(d.autoOff, AutoOffOption.fifteen);
    });

    test('三档齐全，标签正确', () {
      expect(AutoOffOption.values.map((e) => e.label).toList(),
          ['15 分钟', '30 分钟', '永久开启']);
      expect(AutoOffOption.fifteen.minutes, 15);
      expect(AutoOffOption.thirty.minutes, 30);
      expect(AutoOffOption.never.minutes, isNull);
    });
  });

  group('开关行为', () {
    test('打开后开始回应探测', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);
      expect(d.isResponding, isTrue);
    });

    test('关闭后停止回应', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);
      await d.setEnabled(false);
      expect(d.isResponding, isFalse);
    });

    test('开关状态会落盘，重启后记得', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);
      await d.setAutoOff(AutoOffOption.thirty);

      // 模拟重启：新建一个控制器，从同一份 prefs 读
      final again = build();
      await again.load();
      expect(again.enabled, isTrue);
      expect(again.autoOff, AutoOffOption.thirty);
    });

    test('重启后不会沿用上次的过期时间', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);

      // 让时间越过原来的 15 分钟
      now = now.add(const Duration(minutes: 16));

      // 重启：应当按新的 15 分钟重新算，而不是立刻过期
      final again = build();
      await again.load();
      expect(again.isResponding, isTrue,
          reason: '重启后应当重新计时，否则会出现"刚打开就自动关"');
      expect(again.remaining!.inMinutes, greaterThanOrEqualTo(14));
    });
  });

  group('自动关闭', () {
    test('15 分钟到点后自动停止回应', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);
      expect(d.isResponding, isTrue);

      // 走到 14 分 59 秒 —— 还开着
      now = now.add(const Duration(minutes: 14, seconds: 59));
      expect(d.isResponding, isTrue);

      // 越过 15 分钟 —— 自动关
      now = now.add(const Duration(seconds: 2));
      // 计时器是周期触发的，测试里手动驱动一次 tick
      await _tick(d);
      expect(d.isResponding, isFalse, reason: '到点应当自动停止回应');
      expect(d.enabled, isFalse);
    });

    test('选「永久开启」时不会自己关掉', () async {
      final d = build();
      await d.load();
      await d.setAutoOff(AutoOffOption.never);
      await d.setEnabled(true);

      now = now.add(const Duration(hours: 5));
      await _tick(d);

      expect(d.isResponding, isTrue);
      expect(d.remaining, isNull, reason: '永久开启时没有剩余时间');
    });

    test('剩余时间随时间递减', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);
      // inMinutes 是向下取整，所以用区间断言而不是精确值
      expect(d.remaining!.inSeconds, 15 * 60);

      now = now.add(const Duration(minutes: 5));
      expect(d.remaining!.inSeconds, 10 * 60);
    });

    test('换档位时按新时长重新计时', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);
      now = now.add(const Duration(minutes: 10));

      // 中途换成 30 分钟档：从"现在"起算 30 分钟
      await d.setAutoOff(AutoOffOption.thirty);
      expect(d.remaining!.inSeconds, 30 * 60);
      expect(d.isResponding, isTrue);
    });
  });

  group('前台判定', () {
    test('切到后台停止回应', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);
      expect(d.isResponding, isTrue);

      d.setLifecycle(AppLifecycleState.paused);
      expect(d.isResponding, isFalse,
          reason: '后台不该继续对外可见');
      // 开关本身还是"开"的，只是暂时不回应
      expect(d.enabled, isTrue);
    });

    test('回前台自动恢复回应', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);

      d.setLifecycle(AppLifecycleState.paused);
      expect(d.isResponding, isFalse);

      d.setLifecycle(AppLifecycleState.resumed);
      expect(d.isResponding, isTrue, reason: '回前台应当自动恢复，不用重新打开开关');
    });

    test('inactive 不算后台（弹权限框、拉通知栏不该停）', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);

      d.setLifecycle(AppLifecycleState.inactive);
      expect(d.isResponding, isTrue,
          reason: 'Android 弹权限框/拉通知栏会发 inactive，'
              '拿它当后台会出现"弹个框就搜不到"');
    });

    test('后台时时钟继续走，回前台可能已经过期', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);

      d.setLifecycle(AppLifecycleState.paused);
      // 在后台待满 20 分钟
      now = now.add(const Duration(minutes: 20));
      await _tick(d);

      d.setLifecycle(AppLifecycleState.resumed);
      expect(d.isResponding, isFalse,
          reason: '后台也要计时——否则锁屏放着不管就变成永久暴露了');
    });
  });

  group('冷启动必须把状态同步给接收引擎（回归）', () {
    test('持久化为开启时，load() 之后引擎就该回应探测', () async {
      prefs.enabled = true;
      prefs.autoOff = AutoOffOption.never;
      final d = build();
      await d.load();
      // 之前 load() 只改了内部字段、没同步给引擎：
      // 界面显示正在被附近设备发现，ReceiveEngine 里的标志却是 false，
      // 探测包全被丢弃 —— 表现就是怎么都搜不到，手动拨一下开关才恢复。
      expect(d.isResponding, isTrue);
      expect(ReceiveEngine.instance.discoverable, isTrue);
    });

    test('持久化为关闭时，load() 之后不应回应', () async {
      prefs.enabled = false;
      final d = build();
      await d.load();
      expect(ReceiveEngine.instance.discoverable, isFalse);
    });
  });
}

/// 手动驱动一次控制器的周期计时。
///
/// 控制器内部用 Timer.periodic，测试环境里真实定时器不会自己跑，
/// 这里靠 `await Future.delayed` 推进一下让它有机会触发。
Future<void> _tick(Discoverability d) async {
  await Future<void>.delayed(const Duration(milliseconds: 1100));
}

/// 内存版 prefs，避免测试碰真实文件。
class _FakePrefs implements DiscoverabilityPrefs {
  bool enabled = false;
  AutoOffOption autoOff = AutoOffOption.fifteen;

  @override
  Future<DiscoverabilitySettings> load() async =>
      DiscoverabilitySettings(enabled: enabled, autoOff: autoOff);

  @override
  Future<void> save({
    required bool enabled,
    required AutoOffOption autoOff,
  }) async {
    this.enabled = enabled;
    this.autoOff = autoOff;
  }
}
