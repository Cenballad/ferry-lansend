import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shiguang_desktop/core/dirs_desktop.dart';
import 'package:shiguang_desktop/core/receiver.dart';
import 'package:shiguang_desktop/core/sender.dart';
import 'package:shiguang_desktop/ui/send_page.dart';
import 'package:shiguang_desktop/ui/theme.dart';

/// 发送页空状态的交互范围。
///
/// 用户反馈：鼠标滑进投放区时整块底色泛蓝、描边变亮，像一整张大卡片在发光，
/// 太吵。他的想法是"可交互区域只设定在中间的加号上"，而不是整个窗口。
///
/// 这里锁死：
///   1. 底板不随悬停变色（不再有 brandBright 描边）；
///   2. 加号悬停时有反馈（尺寸/投影变化）；
///   3. 点加号仍然能触发选文件；
///   4. 提示语改成指向加号。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('shiguang_drop_');
    final dirs = _TempDirs(tmp.path);
    SendEngine.instance = SendEngine(dirs: dirs);
    ReceiveEngine.instance = ReceiveEngine(dirs: dirs);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const SendPage()),
    );
    await tester.pump(const Duration(milliseconds: 150));
  }

  testWidgets('提示语指向加号，而不是笼统的「此处」', (tester) async {
    await mount(tester);
    expect(find.text('点击加号选择文件'), findsOneWidget);
    expect(find.text('点击此处选择文件'), findsNothing);
  });

  testWidgets('底板没有随悬停变色的描边', (tester) async {
    await mount(tester);

    // 底板是外层那个圆角 Container。把所有 Container 的 decoration 摊开，
    // 确认没有任何边框用了 brandBright（旧版悬停时就是这个颜色）。
    final containers = tester.widgetList<Container>(find.byType(Container));
    var foundBrandedBorder = false;
    for (final c in containers) {
      final deco = c.decoration;
      if (deco is BoxDecoration && deco.border != null) {
        final border = deco.border!;
        if (border is Border && border.top.color == AppTheme.brandBright) {
          foundBrandedBorder = true;
        }
      }
    }
    expect(
      foundBrandedBorder,
      isFalse,
      reason: '底板不应再有 brandBright 描边——那正是整块泛蓝的来源',
    );
  });

  testWidgets('加号上的点击回调确实接上了', (tester) async {
    await mount(tester);

    final plusIcon = find.byIcon(Icons.add_rounded);
    expect(plusIcon, findsOneWidget);

    final gesture = find.ancestor(
      of: plusIcon,
      matching: find.byType(GestureDetector),
    );
    expect(gesture, findsWidgets, reason: '加号应当被 GestureDetector 包住以接收点击');

    // 只断言"存在 GestureDetector"是不够的——空壳也能通过。
    // 必须确认其中至少有一个真的挂了 onTap，否则点了没反应。
    final wired = tester
        .widgetList<GestureDetector>(gesture)
        .any((g) => g.onTap != null);
    expect(wired, isTrue, reason: '加号外层必须有非空 onTap，否则点它不会有任何反应');
  });

  testWidgets('加号悬停后尺寸变大，说明交互反馈只做在它身上', (tester) async {
    await mount(tester);

    final picker = find.byIcon(Icons.add_rounded);
    final box = find.ancestor(of: picker, matching: find.byType(AnimatedScale));
    expect(box, findsWidgets);

    double scaleOf() => tester.widget<AnimatedScale>(box.first).scale;

    expect(scaleOf(), 1.0, reason: '未悬停时不应放大');

    // 把指针移到加号中心，等动画落定
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: tester.getCenter(picker));
    addTearDown(gesture.removePointer);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(scaleOf(), greaterThan(1.0), reason: '悬停加号应当有放大反馈');

    // 再把指针挪到投放区的空白处：那里不该有任何反馈，
    // 这正是用户抱怨的那块"整片泛蓝"的区域。
    await gesture.moveTo(
      Offset(tester.getTopLeft(find.byType(SendPage)).dx + 40, 200),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      scaleOf(),
      1.0,
      reason: '指针离开加号后应当恢复，说明底板区域不参与交互',
    );
  });
}

class _TempDirs extends AppDirs {
  _TempDirs(this._root);

  final String _root;

  @override
  Future<Directory> support() async => Directory(_root);

  @override
  Future<Directory> documents() async => Directory(_root);
}
