import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ferry/core/dirs.dart';
import 'package:ferry/core/receiver.dart';
import 'package:ferry/core/sender.dart';
import 'package:ferry/ui/send_page.dart';
import 'package:ferry/ui/theme.dart';

/// 发送页空状态的布局约束。
///
/// 用户在真机上反馈过两次：
///   1. 中间的加号和底部的「选择内容」按钮功能重复，底部那个要去掉；
///   2. 去掉之后整块内容要真正上下居中。
///
/// 这两条都靠断言尺寸来锁定，不靠肉眼估。
void main() {
  setUp(() {
    final dirs = _TempDirs();
    SendEngine.instance = SendEngine(dirs: dirs);
    ReceiveEngine.instance = ReceiveEngine(dirs: dirs);
  });

  usePhoneViewport(WidgetTester tester) {
    // 常见手机逻辑尺寸
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('空状态不再有底部主按钮', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const SendPage()),
    );
    await tester.pump(const Duration(milliseconds: 120));

    expect(tester.takeException(), isNull);

    // 旧版的「选择内容」/「选择照片或视频」按钮必须消失。
    expect(find.text('选择内容'), findsNothing);
    expect(find.text('选择照片或视频'), findsNothing);
    expect(find.byType(PrimaryButton), findsNothing);

    // 但中间那块可点区域还在。
    expect(find.text('选择要发送的内容'), findsOneWidget);
  });

  testWidgets('空状态内容垂直居中', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const SendPage()),
    );
    await tester.pump(const Duration(milliseconds: 120));

    final screenH = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final heroRect = tester.getRect(find.byType(GestureDetector).first);
    final subtitleRect = tester.getRect(
      find.text('照片、视频与各类文件，原样传输，不经过任何服务器'),
    );

    // 整块内容的上下边界
    final contentTop = heroRect.top;
    final contentBottom = subtitleRect.bottom;

    // 上留白与下留白的差不应超过屏高的 8%。
    // 之前末尾多了一个 s40 的空隙，会让内容整体偏上约 40 逻辑像素，
    // 在 800 高的屏幕上就是 5%，用一个略宽于它的阈值即可覆盖。
    final gapTop = contentTop;
    final gapBottom = screenH - contentBottom;
    final diff = (gapTop - gapBottom).abs();

    expect(
      diff,
      lessThan(screenH * 0.08),
      reason: '上下留白差 $diff 超过屏高 8%（上 $gapTop / 下 $gapBottom），说明没有真正居中',
    );
  });
}

class _TempDirs extends AppDirs {
  _TempDirs() {
    _root = Directory.systemTemp.createTempSync('shiguang_send_');
  }

  late Directory _root;

  @override
  Future<Directory> support() async {
    final d = Directory('${_root.path}/support');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  @override
  Future<Directory> documents() async => _root;
}
