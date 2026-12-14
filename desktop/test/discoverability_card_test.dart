import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shiguang_desktop/core/discoverability.dart';
import 'package:shiguang_desktop/ui/discoverability_card.dart';
import 'package:shiguang_desktop/ui/theme.dart';

/// 「可被发现」卡片的布局与交互。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakePrefs prefs;
  late DateTime now;
  late Discoverability controller;

  setUp(() {
    prefs = _FakePrefs();
    now = DateTime(2026, 10, 19, 12, 0, 0);
    controller = Discoverability(prefs: prefs, clock: () => now);
  });

  /// 挂载卡片，并在测试体内就把控制器关掉。
  ///
  /// 不能只在 tearDown 里 dispose：`testWidgets` 会在**测试体结束时**校验
  /// "有没有待处理的计时器"，而 tearDown 在那之后才跑。控制器开着自动关闭时
  /// 有 1 秒周期计时器，所以必须在这里收掉，否则报 `!timersPending`。
  Future<void> mount(WidgetTester tester) async {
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
  }

  /// 挂载卡片，并在测试体内就把控制器关掉。
  ///
  /// 不能只在 tearDown 里 dispose：`testWidgets` 会在**测试体结束时**校验
  /// "有没有待处理的计时器"，而 tearDown 在那之后才跑。控制器开着自动关闭时
  /// 有 1 秒周期计时器，所以必须在这里收掉，否则报 `!timersPending`。
  Future<void> mountAndDispose(WidgetTester tester) async {
    await mount(tester);
    controller.dispose();
  }

  testWidgets('档位菜单从时间胶囊旁弹出，而不是屏幕居中', (tester) async {
    // 用户反馈：时间选项弹窗不美观，希望从"自动关闭"那个胶囊旁边弹出来。
    //
    // 这条断言量的是**位置关系**：菜单左边缘应当贴近胶囊左边缘、
    // 顶边在胶囊下方。如果退回 showDialog（居中）或底部抽屉，就会失败。
    await controller.load();
    await controller.setEnabled(true);
    await mount(tester);

    final chip = find.text('15 分钟');
    expect(chip, findsOneWidget);
    final chipRect = tester.getRect(chip);

    await tester.tap(chip);
    await tester.pumpAndSettle();

    // 菜单项出现
    expect(find.text('30 分钟'), findsOneWidget);
    expect(find.text('永久开启'), findsOneWidget);

    // 菜单面板：取菜单项所在的那一层
    final menuItem = tester.getRect(find.text('30 分钟'));
    final optionRect = tester.getRect(find.text('15 分钟').last);

    // 菜单里的选项应当落在胶囊**下方**（不是屏幕中央）
    expect(
      optionRect.top,
      greaterThan(chipRect.bottom - 1),
      reason: '菜单项出现在胶囊上方了，说明不是从它旁边弹出',
    );

    // 横向也应当贴近胶囊（居中的话会落在屏幕中间，离得很远）
    expect(
      (menuItem.left - chipRect.left).abs(),
      lessThan(60),
      reason: '菜单离胶囊太远（左差 ${(menuItem.left - chipRect.left).abs()}），'
          '像是居中弹窗而不是贴着控件弹出',
    );

    // 收尾：关掉菜单再 dispose
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    controller.dispose();
  });

  testWidgets('三档时长在菜单里居中，菜单也压在胶囊正下方', (tester) async {
    // 用户反馈：可选的时间没居中。
    //
    // 具体表现：三档标签宽度不同，左对齐时右边缘参差不齐；
    // 菜单比胶囊宽时又会整体向右探出，看着像"偏了"。
    // 这里量三件事：每个标签在自己的行里居中、菜单整体居中于胶囊、
    // 标签之间相互对齐。
    await controller.load();
    await controller.setEnabled(true);
    await mount(tester);

    final chipLabel = tester.getRect(find.text('15 分钟'));

    await tester.tap(find.text('15 分钟'));
    await tester.pumpAndSettle();

    final items = find.byType(PopupMenuItem<AutoOffOption>);
    expect(items, findsNWidgets(3));

    // 菜单面板 = 三个菜单项的并集（每一项都撑满面板宽度）。
    var panel = tester.getRect(items.at(0));
    for (var i = 1; i < 3; i++) {
      panel = panel.expandToInclude(tester.getRect(items.at(i)));
    }

    const labels = ['15 分钟', '30 分钟', '永久开启'];
    for (final label in labels) {
      final r = tester.getRect(find.text(label).last);
      expect(
        (r.center.dx - panel.center.dx).abs(),
        lessThanOrEqualTo(1.0),
        reason: '「$label」没有居中：它的中心 ${r.center.dx}，'
            '菜单中心 ${panel.center.dx}',
      );
    }

    // 三档标签的中心必须落在同一条竖线上（这才是"排列整齐"）。
    final centers = [
      for (final label in labels) tester.getRect(find.text(label).last).center.dx,
    ];
    expect(
      centers.toSet().length,
      1,
      reason: '三档标签的中心没对齐：$centers',
    );

    // 菜单本身居中于胶囊：宽度按胶囊给，左右留白对称。
    expect(
      (panel.center.dx - chipLabel.center.dx).abs(),
      lessThanOrEqualTo(16.0),
      reason: '菜单没压在胶囊正下方（菜单中心 ${panel.center.dx}，'
          '胶囊文字中心 ${chipLabel.center.dx}）',
    );

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    controller.dispose();
  });

  testWidgets('卡片保持紧凑，分量比「发送/接收」轻', (tester) async {
    // 用户反馈：这个按钮太大，整个框里的文字和空隙都偏大。
    //
    // 它是个"设置项"，不该和主功能入口一样重。默认 Switch 是 60x40，
    // 比一行正文高得多，会把整卡撑起来，所以收成约 33x24，
    // 内边距也从 s20 收到 s12。
    await controller.load();
    await mountAndDispose(tester);

    final cardHeight = tester.getRect(find.byType(DiscoverabilityCard)).height;
    expect(
      cardHeight,
      lessThan(120),
      reason: '卡片高 $cardHeight，太占地方了（收紧后应当约 108）',
    );

    final sw = tester.getRect(find.byType(Switch));
    expect(
      sw.width,
      lessThan(45),
      reason: '开关宽 ${sw.width}，还是默认的 60 那么大',
    );
    expect(sw.height, lessThan(32));
  });

  testWidgets('标题与开关在同一行且纵向对齐', (tester) async {
    await controller.load();
    await mountAndDispose(tester);

    final title = tester.getRect(find.text('可被发现'));
    final sw = tester.getRect(find.byType(Switch));

    // 两者纵向中心应当接近：偏差超过一个行高就说明错位了。
    expect(
      (title.center.dy - sw.center.dy).abs(),
      lessThan(10),
      reason: '标题中心 ${title.center.dy} 与开关中心 ${sw.center.dy} 差得太多，'
          '看起来就不在一条线上',
    );

    // 开关在右侧
    expect(sw.left, greaterThan(title.right));
  });

  testWidgets('默认关闭时显示对应状态文案', (tester) async {
    await controller.load();
    await mountAndDispose(tester);

    expect(find.textContaining('已关闭'), findsOneWidget);
    expect(find.textContaining('扫码仍可连接'), findsOneWidget);
  });

  testWidgets('说明里写明关掉不影响扫码、以及关窗口是藏托盘', (tester) async {
    await controller.load();
    await mountAndDispose(tester);

    expect(find.textContaining('无法自动搜索到你'), findsOneWidget);
    expect(find.textContaining('扫码或配对码连接'), findsOneWidget);
    expect(find.textContaining('最小化到托盘'), findsOneWidget);
  });

  testWidgets('打开后出现自动关闭档位，且显示剩余时间', (tester) async {
    await controller.load();
    await controller.setEnabled(true);
    await mountAndDispose(tester);

    expect(find.text('自动关闭'), findsOneWidget);
    expect(find.text('15 分钟'), findsOneWidget);
    expect(find.textContaining('剩余'), findsOneWidget);
  });

  testWidgets('关闭时先弹确认框，取消则不关', (tester) async {
    await controller.load();
    await controller.setEnabled(true);
    await mountAndDispose(tester);

    // 点开关尝试关闭
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    // 应当出现确认框
    expect(find.text('关闭「可被发现」？'), findsOneWidget);
    expect(find.textContaining('无法自动搜索到你'), findsWidgets);

    // 点取消 —— 开关应当保持打开
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(controller.enabled, isTrue, reason: '点了取消不该真的关掉');
  });

  testWidgets('确认框点「关闭」才真的关', (tester) async {
    await controller.load();
    await controller.setEnabled(true);
    // 这里不能先用 mountAndDispose：点开关会触发 notifyListeners，
    // 而控制器一旦 dispose 就会报 "used after being disposed"。
    // 所以先挂载、操作完、再收掉计时器。
    await mount(tester);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    expect(controller.enabled, isFalse);

    // 操作完再 dispose，满足 testWidgets 的"无待处理计时器"校验。
    controller.dispose();
  });
}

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
