import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shiguang_desktop/core/dirs_desktop.dart';
import 'package:shiguang_desktop/ui/shell.dart';
import 'package:shiguang_desktop/ui/theme.dart';

/// 顶部栏右端的「文件保存路径」必须真正贴到窗口右边。
///
/// 用户反馈：右上角那个路径没右对齐，看着难受。
///
/// 根因是 Row 里写了 `Spacer()` + `Flexible(child: path)`：
/// Row 里两个 flex 子项会平分剩余空间，而 Flexible 是 loose 约束，
/// 路径块只占自己的自然宽度，剩下那一半就空在右侧。
/// 换成单个 Expanded + MainAxisAlignment.end 之后才真正靠右。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('shiguang_topbar_');
    DesktopPaths.debugBaseOverride = tmp.path;
    DesktopDirs.debugResetForTest();
  });

  tearDown(() {
    DesktopPaths.debugBaseOverride = null;
    DesktopDirs.debugResetForTest();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> mount(WidgetTester tester, Size size) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const ShellPage()),
    );
    // 顶部栏要异步读路径，多给几帧。
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// 顶部栏右侧的固定留白：
  /// 容器内边距 s20(20) + 「更改路径」按钮自身的水平内边距 s6(6) = 26。
  ///
  /// 断言"按钮文字右边缘到窗口右边"的距离，必须把这 26 算进去；
  /// 真正要防的是"路径块停在中间、右边空一大截"那种情况。
  const rightPadding = AppTheme.s20 + AppTheme.s6;

  testWidgets('「更改路径」按钮贴到窗口右边缘', (tester) async {
    const width = 1200.0;
    await mount(tester, const Size(width, 800));

    final btn = tester.getRect(find.text('更改路径'));
    final gapRight = width - btn.right;
    expect(
      gapRight,
      lessThanOrEqualTo(rightPadding + 1),
      reason: '按钮右侧还剩 ${gapRight.toStringAsFixed(1)}px 空白，'
          '说明路径块没有真正右对齐',
    );
  });

  testWidgets('路径文字与按钮在同一行且整体靠右', (tester) async {
    const width = 1200.0;
    await mount(tester, const Size(width, 800));

    final label = tester.getRect(find.text('文件保存路径'));
    final btn = tester.getRect(find.text('更改路径'));

    // 两者纵向对齐（同一行）
    expect(
      (label.center.dy - btn.center.dy).abs(),
      lessThan(4),
      reason: '路径说明与按钮应当在同一行',
    );

    // 说明文字在按钮左侧，且整块内容明显偏右半区
    expect(label.right, lessThanOrEqualTo(btn.left));
    expect(
      label.left,
      greaterThan(width / 2),
      reason: '路径块应当位于窗口右半边，而不是停在中间',
    );
  });

  testWidgets('窗口变窄时路径省略而不是把按钮挤出去', (tester) async {
    // 窄窗口下路径很长，应当收缩省略，按钮仍然可见且贴右。
    const width = 800.0;
    await mount(tester, const Size(width, 800));
    expect(tester.takeException(), isNull);

    final btn = tester.getRect(find.text('更改路径'));
    expect(btn.right, lessThanOrEqualTo(width));
    expect(
      width - btn.right,
      lessThanOrEqualTo(rightPadding + 1),
      reason: '窄窗口下按钮仍应贴右',
    );
  });
}
