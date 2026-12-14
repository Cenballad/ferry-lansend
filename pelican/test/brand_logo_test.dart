import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ferry/ui/shell.dart';
import 'package:ferry/ui/theme.dart';

/// 首页左上角 logo 不该有黑边。
///
/// 用户反馈：手机端主页那个 logo 有四条黑边。
///
/// 根因是 Container 的 Border.all + Clip.antiAlias 包着 BoxFit.cover 的图：
/// 描边向内占 1px，图片又铺满整个盒子，圆角处抗锯齿的半透明像素和浅色描边
/// 混色，四周就显出一圈偏暗的轮廓。电脑端一直用纯 ClipRRect，所以没这问题。
///
/// 这里从**结构**上锁死：图标外层必须是 ClipRRect，且不得再有 Container 描边。
/// 试过用 RepaintBoundary.toImage 采样像素，但测试环境下拿到的是空位图
/// （全 0），那条路不可靠，所以改用结构断言——它能直接命中根因。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: BrandLogo()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('图标用 ClipRRect 做圆角，外层没有 Container 描边', (tester) async {
    await mount(tester);

    final image = find.byType(Image);
    expect(image, findsOneWidget, reason: '品牌标识里应当有一张图标');

    // 1. 必须有 ClipRRect 负责圆角裁切
    final clip = find.ancestor(of: image, matching: find.byType(ClipRRect));
    expect(clip, findsWidgets, reason: '图标应当用 ClipRRect 裁圆角');

    // 2. 图标外层不得再出现带 border 的 Container。
    //    这就是黑边的来源：描边向内占位 + 图片 cover 铺满 + 圆角抗锯齿混色。
    final containers = find.ancestor(
      of: image,
      matching: find.byType(Container),
    );
    for (final c in tester.widgetList<Container>(containers)) {
      final deco = c.decoration;
      if (deco is BoxDecoration && deco.border != null) {
        fail('图标外层不应再有 Container 描边：'
            '它会在圆角处与图片边缘混出一圈暗边（用户看到的黑边）');
      }
    }
  });

  testWidgets('图标尺寸固定为 44，且用 cover 铺满', (tester) async {
    await mount(tester);

    final img = tester.widget<Image>(find.byType(Image));
    // 2026-12-12：随首页大标题（34pt）一起放到 44，
    // 38 的图标配 34 的字会显得头重脚轻。
    expect(img.width, 44);
    expect(img.height, 44);
    expect(img.fit, BoxFit.cover);

    // 高一点的采样质量：图标里有细笔画，medium 会显得糊。
    expect(img.filterQuality, FilterQuality.high);
  });

  testWidgets('品牌标识包含名称与一句话说明', (tester) async {
    await mount(tester);
    expect(find.text('Ferry'), findsOneWidget);
    expect(find.text('两台手机，同一网络，原样直传'), findsOneWidget);
  });
}
