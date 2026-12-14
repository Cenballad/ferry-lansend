import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shiguang_desktop/core/discoverability.dart';
import 'package:shiguang_desktop/ui/discoverability_card.dart';
import 'package:shiguang_desktop/ui/theme.dart';

class _FakePrefs implements DiscoverabilityPrefs {
  @override
  Future<DiscoverabilitySettings> load() async => const DiscoverabilitySettings(
        enabled: true,
        autoOff: AutoOffOption.never,
      );

  @override
  Future<void> save({
    required bool enabled,
    required AutoOffOption autoOff,
  }) async {}
}

/// 「自动关闭」右边那个小角标必须真的在界面上。
///
/// 回归背景：电脑端构建出的图标字体子集里**没有** U+F720
/// （Icons.expand_more_rounded），角标渲染成一片空白——不报错、不崩溃。
/// 手机端同一个图标是好的，所以只有电脑端看着"少了个小角标"。
///
/// 这条测试断言的是渲染树里确实存在这个 Icon、尺寸非零、并且位于标签右侧。
/// 它挡不住"字体缺字形"（widget 测试不加载真实字体），但能挡住
/// "有人顺手把角标删了"这类改动；字形覆盖由 tools/icon_subset_audit.py 守。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('「自动关闭」胶囊右侧有展开角标', (tester) async {
    final controller = Discoverability(prefs: _FakePrefs());
    await controller.load();

    tester.view.physicalSize = const Size(900, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: DiscoverabilityCard(controller: controller),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    final chevron = find.byIcon(Icons.expand_more_rounded);
    expect(chevron, findsOneWidget, reason: '胶囊右侧的展开角标不见了');

    final chevronRect = tester.getRect(chevron);
    final labelRect = tester.getRect(find.text(AutoOffOption.never.label));

    expect(chevronRect.width, greaterThan(0));
    expect(chevronRect.height, greaterThan(0));
    expect(
      chevronRect.left,
      greaterThanOrEqualTo(labelRect.right - 1),
      reason: '角标应当在文字右边（现在是 ${chevronRect.left} vs 文字右 ${labelRect.right}）',
    );

    controller.dispose();
  });
}
