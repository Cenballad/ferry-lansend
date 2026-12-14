import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shiguang_desktop/core/discoverability.dart';
import 'package:shiguang_desktop/ui/shell.dart';
import 'package:shiguang_desktop/ui/theme.dart';

/// 首页在默认窗口尺寸下应当**不需要滚动**就能看全。
///
/// 用户反馈：默认打开时要滚一下才能看到全部内容。
///
/// 根因：`CreateWindow` 的尺寸是**整个窗口**（含标题栏和边框），
/// 标题栏约占 32 逻辑像素。默认给 1040x700 时，内容区只有约 668，
/// 而首页内容约 690 —— 正好差一点，于是多出一条滚动条。
/// 把默认高度提到 820 后就有余量了。
///
/// 这里用「内容底边 <= 内容区高度」来验证，不靠肉眼。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Discoverability controller;

  setUp(() async {
    controller = Discoverability(prefs: _FakePrefs());
    await controller.load();
    Discoverability.instance = controller;
  });

  tearDown(() => controller.dispose());

  /// 默认窗口 1040x820（逻辑像素），减去标题栏约 32。
  const windowWidth = 1040.0;
  const windowHeight = 820.0;
  const titleBarHeight = 32.0;
  const contentHeight = windowHeight - titleBarHeight;

  Future<void> mount(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(windowWidth, contentHeight);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const ShellPage()),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('默认窗口下首页内容完整可见，无需滚动', (tester) async {
    await mount(tester);

    // 首页最后一块内容是「两台设备如何互通」里的第 3 行。
    final last = find.text('用电脑开热点');
    expect(last, findsOneWidget, reason: '引导卡最后一行应当被渲染出来');

    final bottom = tester.getRect(last).bottom;
    expect(
      bottom,
      lessThanOrEqualTo(contentHeight),
      reason: '内容底边 $bottom 超出内容区 $contentHeight，'
          '默认窗口下需要滚动才能看全',
    );
  });

  testWidgets('内容区有余量，不是刚好卡在边界上', (tester) async {
    await mount(tester);

    final last = find.text('用电脑开热点');
    final bottom = tester.getRect(last).bottom;
    // 留至少 20px 余量：卡在边界上很容易因为字体差异又溢出。
    expect(
      contentHeight - bottom,
      greaterThanOrEqualTo(20),
      reason: '只剩 ${contentHeight - bottom}px 余量，太贴边了',
    );
  });

  testWidgets('窗口小于内容时允许滚动（不硬挤）', (tester) async {
    // 窄窗口下不追求"不滚动"——那种尺寸本来就看不下，
    // 能正常滚动、不溢出才是对的。
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(760, 500);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const ShellPage()),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull, reason: '小窗口不该抛布局溢出');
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
