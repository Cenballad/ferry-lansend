import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ferry/core/dirs.dart';
import 'package:ferry/core/discoverability.dart';
import 'package:ferry/core/receiver.dart';
import 'package:ferry/core/sender.dart';
import 'package:ferry/ui/discoverability_card.dart';
import 'package:ferry/ui/receive_page.dart';
import 'package:ferry/ui/send_page.dart';
import 'package:ferry/ui/shell.dart';
import 'package:ferry/ui/theme.dart';

/// 深色模式下的"残留浅色"审计（手机端）。
///
/// 背景：深色模式下反复出现"某处有一条白线 / 一块亮斑"的问题——
/// 底栏分隔线、进度条槽、未激活的步骤圆点、占位底板……
/// 每出现一次就修一处，但根因是同一类错误：**把浅色主题的值写死**。
///
/// 所以这里不逐个截图看，而是把深色模式下的整棵渲染树扫一遍：
/// 凡是"背景/描边/填充"用到了浅色主题的纸感颜色，一律判失败。
///
/// 判定标准（只针对**背景类**颜色，不看文字色）：
///   * 相对亮度 > 0.6 —— 在深色底上必然是"亮块"；
///   * RGB 极差 < 0.12 —— 灰白色系，不是品牌色 / 语义色；
///   * 排除 [Colors.white]：色块上的白字、图标白底是刻意用的白色。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Discoverability controller;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('pelican_dark_');
    final dirs = FixedDirs(root.path.replaceAll(r'\', '/'));
    SendEngine.instance = SendEngine(dirs: dirs);
    ReceiveEngine.instance = ReceiveEngine(dirs: dirs);
    controller = Discoverability(prefs: _FakePrefs());
    await controller.load();
    Discoverability.instance = controller;
  });

  tearDown(() async {
    controller.dispose();
    try {
      await root.delete(recursive: true);
    } on Object {
      // best effort
    }
  });

  void usePhoneViewport(WidgetTester tester) {
    tester.view.devicePixelRatio = 2.0;
    tester.view.physicalSize = const Size(814, 1688); // 逻辑 407x844
    addTearDown(tester.view.reset);
  }

  bool isLightLeftover(Color c) {
    if (c == Colors.white) return false;
    // 半透明色可能是刻意叠加的遮罩，不在此列。
    if (c.a < 1) return false;
    if (c.computeLuminance() <= 0.6) return false;
    final int maxC = [c.r, c.g, c.b].reduce((a, b) => a > b ? a : b).round();
    final int minC = [c.r, c.g, c.b].reduce((a, b) => a < b ? a : b).round();
    return (maxC - minC) / 255 <= 0.12;
  }

  /// 扫一遍树，返回所有"深色底下不该出现的浅色"，附带组件说明。
  ///
  /// [inspected] 回填一共检查了多少个背景类颜色。用它防止审计空转：
  /// 万一渲染树里一个装饰盒都没找到，测试会"通过"但什么都没查。
  List<String> audit(WidgetTester tester, {List<int>? inspected}) {
    final bad = <String>[];
    var count = 0;

    void check(Color? c, String where) {
      if (c == null) return;
      count++;
      if (!isLightLeftover(c)) return;
      final v = c.toARGB32().toRadixString(16).padLeft(8, '0');
      bad.add('$where → 0x${v.toUpperCase()}');
    }

    for (final e in find.byType(DecoratedBox).evaluate()) {
      final box = e.widget as DecoratedBox;
      final d = box.decoration;
      if (d is BoxDecoration) {
        check(d.color, 'BoxDecoration.fill');
        final b = d.border;
        if (b is Border) {
          check(b.top.color, 'BoxDecoration.border.top');
          check(b.bottom.color, 'BoxDecoration.border.bottom');
          check(b.left.color, 'BoxDecoration.border.left');
          check(b.right.color, 'BoxDecoration.border.right');
        } else if (b is BorderDirectional) {
          check(b.top.color, 'BoxDecoration.border.top');
          check(b.bottom.color, 'BoxDecoration.border.bottom');
          check(b.start.color, 'BoxDecoration.border.start');
          check(b.end.color, 'BoxDecoration.border.end');
        }
        final colors = d.gradient?.colors;
        if (colors != null) {
          for (var i = 0; i < colors.length; i++) {
            check(colors[i], 'BoxDecoration.gradient[$i]');
          }
        }
      }
    }

    for (final e in find.byType(ColoredBox).evaluate()) {
      check((e.widget as ColoredBox).color, 'ColoredBox');
    }

    for (final e in find.byType(LinearProgressIndicator).evaluate()) {
      final p = e.widget as LinearProgressIndicator;
      check(p.backgroundColor, 'LinearProgressIndicator.track');
      check(p.valueColor?.value, 'LinearProgressIndicator.bar');
    }

    for (final e in find.byType(Divider).evaluate()) {
      check((e.widget as Divider).color, 'Divider');
    }

    inspected?.add(count);
    // 去重：同一处颜色在树里出现很多次，报一条就够定位了。
    return bad.toSet().toList();
  }

  void expectNoLeftover(WidgetTester tester, String page, {int minColors = 10}) {
    final inspected = <int>[];
    final bad = audit(tester, inspected: inspected);
    expect(inspected.single, greaterThanOrEqualTo(minColors),
        reason: '$page 的审计空转了（只查到 ${inspected.single} 处背景色）');
    expect(bad, isEmpty, reason: '$page 在深色模式下有浅色残留：\n${bad.join('\n')}');
  }

  testWidgets('首页在深色模式下没有浅色残留', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.dark(), home: const ShellPage()),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expectNoLeftover(tester, '首页');
  });

  testWidgets('「可被发现」卡片在深色模式下没有浅色残留', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: DiscoverabilityCard(controller: controller),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    expectNoLeftover(tester, '「可被发现」卡片', minColors: 1);
  });

  testWidgets('发送页在深色模式下没有浅色残留', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.dark(), home: const SendPage()),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.takeException(), isNull);
    // 空状态本来就简单，装饰盒不多；先确认内容真的渲染了，再看颜色。
    expect(find.text('选择要发送的内容'), findsOneWidget);
    expectNoLeftover(tester, '发送页', minColors: 4);
  });

  testWidgets('接收页在深色模式下没有浅色残留', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.dark(), home: const ReceivePage()),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('两台手机如何互通'), findsOneWidget);
    expectNoLeftover(tester, '接收页', minColors: 6);
  });

  test('审计规则本身有效：认得出来浅色残留，也不会误伤深色和品牌色', () {
    bool flagged(Color c) {
      if (c == Colors.white) return false;
      if (c.a < 1) return false;
      if (c.computeLuminance() <= 0.6) return false;
      final int maxC = [c.r, c.g, c.b].reduce((a, b) => a > b ? a : b).round();
      final int minC = [c.r, c.g, c.b].reduce((a, b) => a < b ? a : b).round();
      return (maxC - minC) / 255 <= 0.12;
    }

    // 曾经写死过的那些"纸感"浅色，必须全部命中。
    for (final c in [
      const Color(0xFFEDF1F7),
      AppTheme.surface,
      const Color(0xFFE3E8F0),
      const Color(0xFFE7F7EE), // successSoft，误用时会变成亮绿块
    ]) {
      expect(flagged(c), isTrue, reason: '$c 是浅色残留却漏判了');
    }

    // 深色底色、品牌色、语义色、纯白都不能被判成残留。
    for (final c in [
      AppTheme.surfaceDark,
      AppTheme.cardDark,
      AppTheme.accent,
      AppTheme.brandBright,
      AppTheme.danger,
      Colors.white,
    ]) {
      expect(flagged(c), isFalse, reason: '$c 被误判成浅色残留了');
    }
  });
}

class _FakePrefs implements DiscoverabilityPrefs {
  DiscoverabilitySettings settings = const DiscoverabilitySettings(
    enabled: false,
    autoOff: AutoOffOption.thirty,
  );

  @override
  Future<DiscoverabilitySettings> load() async => settings;

  @override
  Future<void> save({
    required bool enabled,
    required AutoOffOption autoOff,
  }) async =>
      settings = DiscoverabilitySettings(enabled: enabled, autoOff: autoOff);
}
