import 'package:flutter_test/flutter_test.dart';

import 'package:shiguang_desktop/core/discoverability.dart';

/// 电脑端的「可被发现」状态机。
///
/// 与手机端的差别：**没有前台判定**。窗口关掉只是藏进托盘，
/// 进程和 Dart 引擎都还活着，监听也继续，所以只要开关开着就一直可被发现。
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
      expect(d.isResponding, isFalse);
    });

    test('默认档位是 15 分钟', () async {
      final d = build();
      await d.load();
      expect(d.autoOff, AutoOffOption.fifteen);
    });

    test('三档与手机端完全一致', () {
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

    test('toggle 能来回切', () async {
      final d = build();
      await d.load();
      await d.toggle();
      expect(d.enabled, isTrue);
      await d.toggle();
      expect(d.enabled, isFalse);
    });

    test('状态会落盘，重启后记得', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);
      await d.setAutoOff(AutoOffOption.thirty);

      final again = build();
      await again.load();
      expect(again.enabled, isTrue);
      expect(again.autoOff, AutoOffOption.thirty);
    });

    test('重启后不沿用上次的过期时间', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);
      now = now.add(const Duration(minutes: 16));

      final again = build();
      await again.load();
      expect(again.isResponding, isTrue,
          reason: '重启后应当重新计时，否则会出现"刚打开就自动关"');
    });
  });

  group('自动关闭', () {
    test('15 分钟到点后自动停止回应', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);

      now = now.add(const Duration(minutes: 14, seconds: 59));
      expect(d.isResponding, isTrue);

      now = now.add(const Duration(seconds: 2));
      await _tick();
      expect(d.isResponding, isFalse);
      expect(d.enabled, isFalse);
    });

    test('选「永久开启」时不会自己关掉', () async {
      final d = build();
      await d.load();
      await d.setAutoOff(AutoOffOption.never);
      await d.setEnabled(true);

      now = now.add(const Duration(hours: 5));
      await _tick();
      expect(d.isResponding, isTrue);
      expect(d.remaining, isNull);
    });

    test('换档位时按新时长重新计时', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);
      now = now.add(const Duration(minutes: 10));

      await d.setAutoOff(AutoOffOption.thirty);
      expect(d.remaining!.inSeconds, 30 * 60);
    });
  });

  group('托盘提示', () {
    test('关闭时提示写明状态', () async {
      final d = build();
      await d.load();
      final tip = d.debugTooltip();
      expect(tip, contains('已关闭'));
    });

    test('开启且选了永久开启时提示正在等待接收', () async {
      final d = build();
      await d.load();
      await d.setAutoOff(AutoOffOption.never);
      await d.setEnabled(true);
      final tip = d.debugTooltip();
      expect(tip, contains('正在等待接收'));
    });

    test('开启且会过期时提示带上剩余分钟', () async {
      final d = build();
      await d.load();
      await d.setEnabled(true);
      final tip = d.debugTooltip();
      expect(tip, contains('剩余'));
      expect(tip, contains('分钟'));
    });
  });
}

/// 手动驱动一次控制器的周期计时。
Future<void> _tick() async {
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
