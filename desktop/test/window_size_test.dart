import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shiguang_desktop/core/dirs_desktop.dart';
import 'package:shiguang_desktop/core/receiver.dart';
import 'package:shiguang_desktop/core/sender.dart';
import 'package:shiguang_desktop/ui/shell.dart';
import 'package:shiguang_desktop/ui/theme.dart';

/// 窄窗口不能把界面挤崩。
///
/// 用户反馈：窗口缩得太小，首页「发送 / 接收」两张卡片里的标题会变成竖排
/// 单字，看起来像板块崩坏。
///
/// 两层防线：
///   1. C++ 侧 WM_GETMINMAXINFO 限制最小尺寸（760×560 逻辑像素）；
///   2. Dart 侧在可用宽度不足 560 时改成上下堆叠（这条能在测试里验证，
///      因为高 DPI 缩放会让逻辑宽度比物理宽度小得多，光靠最小尺寸不够）。
///
/// 这里验证的是第 2 层：给定若干窄宽度，界面不许抛布局溢出异常。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('shiguang_narrow_');
    DesktopPaths.debugBaseOverride = tmp.path;
    final dirs = DesktopDirs();
    SendEngine.instance = SendEngine(dirs: dirs);
    ReceiveEngine.instance = ReceiveEngine(dirs: dirs);
  });

  tearDown(() {
    DesktopPaths.debugBaseOverride = null;
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  /// 按逻辑尺寸挂载首页。
  Future<void> mountAt(WidgetTester tester, Size logical) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = logical;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const ShellPage()),
    );
    // 首页有网络探测等异步内容，给几帧让它落定。
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets('最小尺寸 760x560 下不溢出', (tester) async {
    await mountAt(tester, const Size(760, 560));
    expect(tester.takeException(), isNull);
    expect(find.text('发送'), findsOneWidget);
    expect(find.text('接收'), findsOneWidget);
  });

  testWidgets('内容区很窄时「发送/接收」改为上下堆叠', (tester) async {
    // 去掉左侧导航栏后内容区能占满窗口，触发堆叠需要更窄的窗口。
    // 实测：600 触发堆叠，620 起不触发（阈值是内容区 560，
    // 内容区 = 窗口宽 - 左右 gutter 各 20）。
    await mountAt(tester, const Size(600, 700));
    expect(tester.takeException(), isNull);

    final sendRect = tester.getRect(find.text('发送'));
    final receiveRect = tester.getRect(find.text('接收'));

    // 堆叠时两张卡片的标题纵向错开、横向基本对齐。
    expect(
      receiveRect.top,
      greaterThan(sendRect.top + 1),
      reason: '窄宽度下应当上下排列，接收在发送下方',
    );
    expect(
      (receiveRect.left - sendRect.left).abs(),
      lessThan(24),
      reason: '堆叠后两张卡片左边缘应当对齐',
    );
  });

  testWidgets('窗口足够宽时仍是并排', (tester) async {
    await mountAt(tester, const Size(1400, 900));
    expect(tester.takeException(), isNull);

    final sendRect = tester.getRect(find.text('发送'));
    final receiveRect = tester.getRect(find.text('接收'));

    expect(
      receiveRect.left,
      greaterThan(sendRect.left),
      reason: '宽窗口下接收应在发送右侧',
    );
    expect(
      (receiveRect.top - sendRect.top).abs(),
      lessThan(4),
      reason: '并排时两张卡片标题应大致同高',
    );
  });

  testWidgets('标题不会被挤成竖排（单行宽度远大于单字）', (tester) async {
    await mountAt(tester, const Size(760, 560));
    expect(tester.takeException(), isNull);

    final sendRect = tester.getRect(find.text('发送'));
    // 两个字横排的高度应当明显小于宽度；纵向堆字时高度会接近两倍宽。
    expect(
      sendRect.height,
      lessThan(sendRect.width),
      reason: '标题被竖排说明宽度不够，布局仍然崩了',
    );
  });

  testWidgets('并排时两张卡片高度必须一致', (tester) async {
    // 用户反馈：特定窗口大小下左右两个按钮大小不一样。
    //
    // 根因是 Row 默认 crossAxisAlignment.center，两张卡片各自按内容收缩；
    // 「接收」副标题更长，在窄窗口里折成两行，于是右边那张就比左边高。
    // 修法是用 IntrinsicHeight 包住 Row（不能直接 stretch，ListView 高度无界）。
    //
    // 用 640：刚好还在并排区间（阈值 560），且窄到副标题会折行——
    // 这正是用户遇到问题的那种窗口尺寸。
    await mountAt(tester, const Size(640, 800));
    expect(tester.takeException(), isNull);

    double cardHeight(String label) {
      final finder = find.ancestor(
        of: find.text(label),
        matching: find.byType(AnimatedContainer),
      );
      return tester.getRect(finder.first).height;
    }

    final sendH = cardHeight('发送');
    final receiveH = cardHeight('接收');
    expect(
      (sendH - receiveH).abs(),
      lessThan(1.0),
      reason: '两张卡片高度差 ${(sendH - receiveH).abs()}，应当等高',
    );
  });

  testWidgets('防火墙提示的按钮文案是「知道了」', (tester) async {
    // 提示条在 initState 里读真实配置文件，必须用 runAsync 推进真实 IO，
    // 否则它会一直停在"还没读出来"的空状态（不会渲染任何东西）。
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.reset);

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.build(), home: const ShellPage()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      await tester.pump();
    });

    expect(find.text('知道了'), findsOneWidget);
    expect(find.text('知道'), findsNothing);
  });
}
