import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiguang_desktop/core/dirs_desktop.dart';
import 'package:shiguang_desktop/core/receiver.dart';
import 'package:shiguang_desktop/core/sender.dart';
import 'package:shiguang_desktop/ui/peer_request.dart';
import 'package:shiguang_desktop/ui/receive_page.dart';
import 'package:shiguang_desktop/ui/send_page.dart';
import 'package:shiguang_desktop/ui/theme.dart';

/// 页面渲染测试。
///
/// 这些用例的价值很具体：桌面端页面一旦布局约束出错，界面会**静默变成空白**
/// ——不报错、不崩溃，只是什么都看不见。这种问题靠截图很难发现，
/// 用断言"关键文案是否存在"则一眼就能定位。
///
/// 回归背景：发送页曾经因为 bottomNavigationBar 里用了 Align 撑满高度，
/// 把 body 压成 0 高，导致 ListView 一个子项都不构建，正文全空。
void main() {
  setUp(() {
    final dirs = _TempDirs();
    SendEngine.instance = SendEngine(dirs: dirs);
    ReceiveEngine.instance = ReceiveEngine(dirs: dirs);
  });

  /// 桌面窗口比测试默认的 800x600 大。视口不设大的话，
  /// ListView 里的内容会被裁到视口外，断言会误报失败。
  void useDesktopViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(2080, 1400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('发送页空状态完整渲染', (tester) async {
    useDesktopViewport(tester);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const SendPage()),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);

    // 正文必须有内容——这是防"静默空白"的核心断言。
    expect(find.text('选择要发送的文件'), findsOneWidget);
    // 可点击的只有中间那个加号，所以提示语明确指向它。
    // 这里断言提示存在，保证入口仍然明确。
    expect(find.text('点击加号选择文件'), findsOneWidget);

    // 底栏也要在，否则说明 bottomNavigationBar 抢走了 body 的高度。
    expect(
      find.byWidgetPredicate((w) => w.runtimeType.toString() == '_BottomBar'),
      findsOneWidget,
    );
  });

  testWidgets('接收页能渲染二维码区域', (tester) async {
    useDesktopViewport(tester);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const ReceivePage()),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    // 桌面端接收页必须保留扫码入口：这是"手机 → 电脑"方向的唯一路径。
    expect(find.text('用手机扫描此二维码'), findsOneWidget);
    expect(find.text('两台设备如何互通'), findsOneWidget);
  });

  testWidgets('接收确认弹窗不会横向拉满', (tester) async {
    useDesktopViewport(tester);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const ReceivePage()),
    );
    await tester.pump(const Duration(milliseconds: 100));

    // 直接构造一个待确认请求，检查弹窗尺寸。
    // 回归背景：Dialog 里那行按钮用了 Expanded，没有内在宽度，
    // 会把弹窗撑到屏幕宽度，桌面上看起来又长又空。
    final pending = PendingRequest(
      senderName: 'HUAWEI SGT-AL10',
      fileCount: 1,
      totalBytes: 560000,
      host: '192.168.31.56',
      arrivedAt: DateTime.now(),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              // 只构建弹窗本体，不依赖引擎状态。
              return Center(
                child: PeerRequestDialog(pending: pending),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    // Dialog 组件本身会撑满全屏，真正决定观感的是里面那张卡片。
    final cardSize =
        tester.getSize(find.byKey(const Key('peer-request-card')));
    // ignore: avoid_print
    print('CARD w=${cardSize.width}');
    expect(cardSize.width, lessThanOrEqualTo(400));
  });

  testWidgets('主题在浅色与深色下都能构建', (tester) async {
    for (final dark in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(dark: dark),
          home: const Scaffold(body: Text('x')),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
  });
}

/// 测试用的临时目录，避免碰到用户真实的下载文件夹。
class _TempDirs extends AppDirs {
  _TempDirs() {
    _root = Directory.systemTemp.createTempSync('shiguang_test_');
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
