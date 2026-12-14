import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ferry/core/discoverability.dart';
import 'package:ferry/ui/discoverability_card.dart';
import 'package:ferry/ui/theme.dart';

/// 手机端「可被发现」卡片的布局与交互。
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

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: DiscoverabilityCard(controller: controller),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// 挂载并在测试体内收掉计时器。
  ///
  /// 不能只靠 tearDown：testWidgets 会在测试体结束时校验"有无待处理计时器"，
  /// 而 tearDown 在那之后才跑。
  Future<void> mountAndDispose(WidgetTester tester) async {
    await mount(tester);
    controller.dispose();
  }

  testWidgets('默认关闭时显示对应状态文案', (tester) async {
    await controller.load();
    await mountAndDispose(tester);

    expect(find.textContaining('已关闭'), findsOneWidget);
    expect(find.textContaining('扫码仍可连接'), findsOneWidget);
  });

  testWidgets('说明里写明关掉不影响扫码', (tester) async {
    await controller.load();
    await mountAndDispose(tester);

    expect(find.textContaining('无法自动搜索到你'), findsOneWidget);
    expect(find.textContaining('扫码或'), findsWidgets);
  });

  testWidgets('打开后出现自动关闭档位与剩余时间', (tester) async {
    await controller.load();
    await controller.setEnabled(true);
    await mountAndDispose(tester);

    expect(find.text('自动关闭'), findsOneWidget);
    expect(find.text('15 分钟'), findsOneWidget);
    expect(find.textContaining('剩余'), findsOneWidget);
  });

  testWidgets('档位菜单从时间胶囊旁弹出，而不是底部抽屉', (tester) async {
    // 用户反馈：时间选项弹窗不美观，希望从"自动关闭"那个胶囊旁边弹出来。
    //
    // 这条断言量**位置关系**：菜单项应当落在胶囊下方且横向贴近它。
    // 如果退回底部抽屉，菜单项会跑到屏幕很下方、离胶囊很远。
    await controller.load();
    await controller.setEnabled(true);
    await mount(tester);

    final chip = find.text('15 分钟');
    expect(chip, findsOneWidget);
    final chipRect = tester.getRect(chip);

    await tester.tap(chip);
    await tester.pumpAndSettle();

    expect(find.text('30 分钟'), findsOneWidget);
    expect(find.text('永久开启'), findsOneWidget);

    final halfHour = tester.getRect(find.text('30 分钟'));
    final firstOption = tester.getRect(find.text('15 分钟').last);

    // 菜单项在胶囊下方
    expect(
      firstOption.top,
      greaterThan(chipRect.bottom - 1),
      reason: '菜单项出现在胶囊上方，不是从它旁边弹出',
    );

    // 而且不能离得太远（底部抽屉会离得很远）
    expect(
      firstOption.top - chipRect.bottom,
      lessThan(60),
      reason: '菜单离胶囊 ${firstOption.top - chipRect.bottom}px，太远了，'
          '像是底部抽屉而不是贴着控件弹出',
    );

    // 横向贴近
    expect(
      (halfHour.left - chipRect.left).abs(),
      lessThan(60),
      reason: '菜单横向离胶囊太远',
    );

    // 收尾：关掉菜单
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

    final centers = [
      for (final label in labels) tester.getRect(find.text(label).last).center.dx,
    ];
    expect(centers.toSet().length, 1, reason: '三档标签的中心没对齐：$centers');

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

  testWidgets('选中的档位用颜色和字重突出', (tester) async {
    await controller.load();
    await controller.setAutoOff(AutoOffOption.thirty);
    await controller.setEnabled(true);
    await mount(tester);

    await tester.tap(find.text('30 分钟'));
    await tester.pumpAndSettle();

    // 菜单里应当出现三个选项，且当前档位（30 分钟）被突出显示。
    // 之前用单选圆点标记，但圆点只能放左边，会把文字整排推右、
    // 三档标签左右不齐；改成颜色 + 字重后文字才能真正居中。
    expect(find.text('15 分钟'), findsWidgets);
    expect(find.text('30 分钟'), findsWidgets);
    expect(find.text('永久开启'), findsOneWidget);

    final selected = tester.widget<Text>(find.text('30 分钟').last);
    expect(selected.style?.color, AppTheme.brandBright);
    expect(selected.style?.fontWeight, FontWeight.w600);

    final plain = tester.widget<Text>(find.text('15 分钟').last);
    expect(plain.style?.color, isNull, reason: '未选中的档位不该用品牌色');

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    controller.dispose();
  });

  testWidgets('选一个新档位后卡片上显示新值', (tester) async {
    await controller.load();
    await controller.setEnabled(true);
    await mount(tester);

    expect(find.text('15 分钟'), findsOneWidget);

    await tester.tap(find.text('15 分钟'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('永久开启'));
    await tester.pumpAndSettle();

    expect(controller.autoOff, AutoOffOption.never);
    expect(find.text('永久开启'), findsOneWidget);
    // 选「永久开启」后剩余时间提示应当消失
    expect(find.textContaining('不会自动关闭'), findsOneWidget);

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
