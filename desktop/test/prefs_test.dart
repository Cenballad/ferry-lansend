import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:shiguang_desktop/core/dirs_desktop.dart';
import 'package:shiguang_desktop/core/prefs.dart';
import 'package:shiguang_desktop/ui/shell.dart';

/// 首页防火墙提示的「知道」行为。
///
/// 用户反馈：这条黄色提示常驻在首页底部，太碍眼，希望第一次提示、
/// 点「知道」之后就别再出现。这里锁死四件事：
///   1. 没点过时提示可见；
///   2. 点「知道」后提示消失；
///   3. 关闭状态写进了 prefs.json；
///   4. 已关闭时重新构造组件，提示不再出现（模拟下次启动）。
///
/// 注意：组件在 initState 里读真实文件，所以必须用 tester.runAsync 让
/// 真实 IO 跑起来——普通的 pump 只推进虚拟时钟，await 文件系统会一直挂着，
/// 结果就是组件永远停在「还没读出来」的空状态，让人误以为逻辑写错了。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('shiguang_prefs_');
    // 把配置根指到临时目录，并清掉跨测试存活的静态状态。
    // 不加这两步的话，前面跑过的 save_path 系列测试会把 debugBaseOverride
    // 留在别处，这里的 FirewallTip 就去读真实用户配置了。
    DesktopPaths.debugBaseOverride = tmp.path;
    DesktopDirs.debugResetForTest();
  });

  tearDown(() {
    DesktopPaths.debugBaseOverride = null;
    DesktopDirs.debugResetForTest();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  File prefsFile() => File(p.join(tmp.path, 'prefs.json'));

  const tipText = '首次运行时 Windows 会询问是否允许本应用通过防火墙，请选择「允许」。'
      '若选择了「取消」，附近的设备将无法被发现。';

  group('DesktopPrefs 存储', () {
    test('没有文件时给默认值，不抛异常', () async {
      final prefs = await DesktopPrefs.loadIn(tmp.path);
      expect(prefs.getBool(DesktopPrefs.kFirewallTipDismissed), isFalse);
    });

    test('写盘后能读回', () async {
      final prefs = await DesktopPrefs.loadIn(tmp.path);
      await prefs.setBool(DesktopPrefs.kFirewallTipDismissed, true);

      expect(prefsFile().existsSync(), isTrue);
      final again = await DesktopPrefs.loadIn(tmp.path);
      expect(again.getBool(DesktopPrefs.kFirewallTipDismissed), isTrue);
    });

    test('坏 JSON 回退为默认值，不崩', () async {
      prefsFile().writeAsStringSync('{ this is not json');
      final prefs = await DesktopPrefs.loadIn(tmp.path);
      expect(prefs.getBool(DesktopPrefs.kFirewallTipDismissed), isFalse);
    });
  });

  group('FirewallTip 组件', () {
    Widget host(Widget child) => MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(body: Center(child: child)),
        );

    /// 挂载组件并等真实 IO 落定。
    Future<void> mount(WidgetTester tester) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(host(FirewallTip(prefsDirOverride: tmp.path)));
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await tester.pump();
      });
    }

    testWidgets('首次打开：提示可见，「知道」按钮存在', (tester) async {
      await mount(tester);

      expect(find.text(tipText), findsOneWidget);
      expect(find.text('知道了'), findsOneWidget);
    });

    testWidgets('点「知道」后提示消失', (tester) async {
      await mount(tester);
      expect(find.text(tipText), findsOneWidget);

      await tester.runAsync(() async {
        await tester.tap(find.text('知道了'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await tester.pump();
      });

      expect(find.text(tipText), findsNothing);
      expect(find.text('知道了'), findsNothing);
    });

    testWidgets('关闭后写盘：prefs.json 里记下了已关闭', (tester) async {
      await mount(tester);
      await tester.runAsync(() async {
        await tester.tap(find.text('知道了'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await tester.pump();
      });

      expect(prefsFile().existsSync(), isTrue);
      // testWidgets 里的真实文件 IO 必须放进 runAsync，否则这个 await 永远不返回。
      final saved = await tester.runAsync(
        () => DesktopPrefs.loadIn(tmp.path),
      );
      expect(saved!.getBool(DesktopPrefs.kFirewallTipDismissed), isTrue);
    });

    testWidgets('已关闭状态下挂载，提示不出现（等价于下次启动）', (tester) async {
      // 直接预置「已关闭」的状态，而不是在同一棵树上连挂两次：
      // 同一 test 里重复 pumpWidget 会让两个 initState 的异步读取互相纠缠，
      // 之前就因此卡住直到超时。分开验证更稳，也更清楚地表达了意图。
      await tester.runAsync(() async {
        final prefs = await DesktopPrefs.loadIn(tmp.path);
        await prefs.setBool(DesktopPrefs.kFirewallTipDismissed, true);
      });

      await mount(tester);

      expect(find.text(tipText), findsNothing);
      expect(find.text('知道了'), findsNothing);
    });
  });
}
