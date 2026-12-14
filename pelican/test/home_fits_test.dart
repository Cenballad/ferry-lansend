import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ferry/core/discoverability.dart';
import 'package:ferry/ui/shell.dart';
import 'package:ferry/ui/theme.dart';

/// 手机端首页在**常见机型**上应当一屏放下，不用上下滑。
///
/// 用户要求：手机端也要避免这个问题。
///
/// 实测基准：内容需要约 691 逻辑像素。常见机型的可用高度：
///   * 1080x2400 @3x  → 逻辑高 800，减状态栏/手势条约 60 → 740  ✅
///   * 1080x2340 @2.75x → 851 → 791  ✅
///   * 1220x2712 @3x → 904 → 844  ✅
///   * 老机型 720x1280 @2x → 640 → 580  ❌ 这种屏放不下，允许滚动
///
/// 所以断言分两档：常见机型必须不滚动；小屏只要不溢出即可。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Discoverability controller;

  setUp(() async {
    controller = Discoverability(prefs: _FakePrefs());
    await controller.load();
    Discoverability.instance = controller;
  });

  tearDown(() => controller.dispose());

  Future<void> mountAt(WidgetTester tester, Size logical) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = logical;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const ShellPage()),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// 首页最后一行内容：「两台手机如何互通」的第 2 条。
  Finder lastLine() => find.text('用其中一台开热点');

  testWidgets('常见机型（逻辑高 740）一屏放下', (tester) async {
    // 对应 1080x2400 @3x 这类主流机型。
    const height = 740.0;
    await mountAt(tester, const Size(360, height));

    expect(lastLine(), findsOneWidget, reason: '引导卡最后一行应当被渲染');
    final bottom = tester.getRect(lastLine()).bottom;
    expect(
      bottom,
      lessThanOrEqualTo(height),
      reason: '内容底边 $bottom 超出屏高 $height，常见机型上还要滚动',
    );
  });

  testWidgets('大屏机型（逻辑高 844）一屏放下且有余量', (tester) async {
    const height = 844.0;
    await mountAt(tester, const Size(407, height));

    final bottom = tester.getRect(lastLine()).bottom;
    expect(bottom, lessThanOrEqualTo(height));
    expect(
      height - bottom,
      greaterThanOrEqualTo(20),
      reason: '只剩 ${height - bottom}px 余量，太贴边',
    );
  });

  testWidgets('小屏（逻辑高 640）允许滚动，但不能溢出', (tester) async {
    // 老机型 720x1280 @2x 逻辑高只有 640。这种屏放不下是正常的，
    // 能正常滚动、不抛布局异常就是对的——不为了"不滚动"去缩字号，
    // 那会伤害可读性。
    await mountAt(tester, const Size(360, 640));
    expect(tester.takeException(), isNull, reason: '小屏不该抛布局溢出');
  });

  testWidgets('首页包含全部关键区块', (tester) async {
    await mountAt(tester, const Size(360, 740));

    expect(find.text('Ferry'), findsOneWidget);
    expect(find.text('发送'), findsOneWidget);
    expect(find.text('接收'), findsOneWidget);
    expect(find.text('可被发现'), findsOneWidget);
    expect(find.text('两台手机如何互通'), findsOneWidget);
  });
}

class _FakePrefs implements DiscoverabilityPrefs {
  @override
  Future<DiscoverabilitySettings> load() async => const DiscoverabilitySettings(
        enabled: false,
        autoOff: AutoOffOption.fifteen,
      );

  @override
  Future<void> save({
    required bool enabled,
    required AutoOffOption autoOff,
  }) async {}
}
