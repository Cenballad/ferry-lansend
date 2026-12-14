import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiguang_desktop/core/dirs_desktop.dart';
import 'package:shiguang_desktop/core/receiver.dart';
import 'package:shiguang_desktop/core/sender.dart';
import 'package:shiguang_desktop/ui/peer_request.dart';
import 'package:shiguang_desktop/ui/receive_page.dart';
import 'package:shiguang_desktop/ui/send_page.dart';
import 'package:shiguang_desktop/ui/shell.dart';
import 'package:shiguang_desktop/ui/theme.dart';

/// 排版一致性测试。
///
/// 与上一版的关键区别：之前只检查"字重是否在允许集合内"，
/// 这样 w400/w500/w600 混用也能全过 —— 但相邻文字一粗一细的观感问题它抓不到。
///
/// 这一版改成**按语义角色断言**：同一角色的文字必须拿到同一个 (字重, 字号)。
///
/// 回归背景（用户实际反馈过两次）：
///   1. 弹窗里「1 个文件」13px 与「来自…」12px 相邻，看起来一粗一细；
///   2. 发送页「点击此处选择文件」w500 比上方 w400 副标题明显更重；
///   3. 同一款文件名在发送页是 w500，在接收页/历史页是 w600。
void main() {
  setUp(() {
    final dirs = _TempDirs();
    SendEngine.instance = SendEngine(dirs: dirs);
    ReceiveEngine.instance = ReceiveEngine(dirs: dirs);
  });

  void useDesktopViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(2080, 1400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
  }

  /// 从渲染树读每条文字的真实样式（不是源码里的声明值）。
  List<({int weight, double? size, String text})> readStyles(WidgetTester t) {
    final out = <({int weight, double? size, String text})>[];
    for (final e in find.byType(Text).evaluate()) {
      final w = e.widget as Text;
      final ro = e.renderObject;
      if (ro is! RenderParagraph) continue;
      final span = ro.text;
      final st = span is TextSpan ? span.style : null;
      out.add((
        weight: st?.fontWeight?.value ?? 400,
        size: st?.fontSize,
        text: w.data ?? '',
      ));
    }
    return out;
  }

  ({int weight, double? size})? styleOf(WidgetTester t, String text) {
    for (final r in readStyles(t)) {
      if (r.text == text) return (weight: r.weight, size: r.size);
    }
    return null;
  }

  testWidgets('弹窗两行元信息必须同字号同字重', (tester) async {
    useDesktopViewport(tester);
    final pending = PendingRequest(
      senderName: 'HUAWEI SGT-AL10',
      fileCount: 1,
      totalBytes: 176000,
      host: '192.168.31.56',
      arrivedAt: DateTime.now(),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: Scaffold(
          body: Center(child: PeerRequestDialog(pending: pending)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final count = styleOf(tester, '1 个文件 · 约 172 KB');
    final source = styleOf(tester, '来自 192.168.31.56 · 同一 Wi-Fi');

    expect(count, isNotNull, reason: '「文件数」那行没渲染出来');
    expect(source, isNotNull, reason: '「来自」那行没渲染出来');
    expect(source!.size, count!.size,
        reason: '相邻两行元信息字号必须一致，否则看起来一粗一细');
    expect(source.weight, count.weight,
        reason: '相邻两行元信息字重必须一致');
  });

  testWidgets('弹窗两个按钮字重一致', (tester) async {
    useDesktopViewport(tester);
    final pending = PendingRequest(
      senderName: 'HUAWEI SGT-AL10',
      fileCount: 1,
      totalBytes: 176000,
      host: '192.168.31.56',
      arrivedAt: DateTime.now(),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: Scaffold(
          body: Center(child: PeerRequestDialog(pending: pending)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(styleOf(tester, '拒绝')!.weight, styleOf(tester, '接受')!.weight,
        reason: '并排两个按钮的字重必须一致');
  });

  testWidgets('发送页主标题与副标题之间不出现中间字重', (tester) async {
    useDesktopViewport(tester);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const SendPage()),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final title = styleOf(tester, '选择要发送的文件');
    final subtitle =
        styleOf(tester, '照片、视频、文档、压缩包等任意类型，原样传输，不压缩');
    final cta = styleOf(tester, '点击加号选择文件');

    expect(title, isNotNull);
    expect(subtitle, isNotNull);
    expect(cta, isNotNull);

    // 只有两档：标题 w600，正文 w400。不允许出现 w500 这种中间态，
    // 否则蓝色 CTA 会比它上方的灰色说明明显更重。
    expect(title!.weight, 600);
    expect(subtitle!.weight, 400);
    expect(cta!.weight, 400,
        reason: 'CTA 用正文档字重，靠颜色表达可点击，不靠加粗');
    expect(cta.size, subtitle.size,
        reason: 'CTA 与副标题字号一致');
  });

  testWidgets('全局不出现 w500', (tester) async {
    useDesktopViewport(tester);

    // 逐页扫，任何 w500 都算失范。
    final pages = <String, Widget>{
      '发送页': const SendPage(),
      '接收页': const ReceivePage(),
      '首页': const Scaffold(body: HomeTab()),
    };

    for (final entry in pages.entries) {
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.build(), home: entry.value),
      );
      await tester.pump(const Duration(milliseconds: 200));
      for (final r in readStyles(tester)) {
        expect(r.weight, isNot(500),
            reason: '${entry.key}：「${r.text}」用了 w500，'
                '中文在 400/500 间几乎不可辨，只会让相邻文字看着不匀');
      }
    }
  });
}

class _TempDirs extends AppDirs {
  _TempDirs() {
    _root = Directory.systemTemp.createTempSync('shiguang_style2_');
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
