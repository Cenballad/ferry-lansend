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

/// 排版规范测试。
///
/// 背景：之前各页面随手写字号和字重，同一个层级的文字在不同页面大小不一
/// （11/13/14/15/17/18/19 七种字号、w400/w500/w600/w700 混用），
/// 整体看起来就是"粗细不统一"。
///
/// 现在收敛成：
///   字号 —— tDisplay24 / tTitle17 / tSubtitle15 / tBody14 / tLabel13 / tCaption12 / tMicro11
///   字重 —— wBody400 / wMedium500 / wStrong600 / wHeavy700
///
/// 这些用例从渲染树里读**实际生效**的样式，而不是源码里的声明值，
/// 所以能抓到"声明了 w600 但被上层覆盖成 w400"这类问题。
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

  /// 取出当前树上每条文字的真实 (字重, 字号)。
  List<(int weight, double? size, String text)> readStyles(WidgetTester t) {
    final out = <(int, double?, String)>[];
    for (final e in find.byType(Text).evaluate()) {
      final w = e.widget as Text;
      final ro = e.renderObject;
      if (ro is! RenderParagraph) continue;
      final span = ro.text;
      final st = span is TextSpan ? span.style : null;
      out.add((
        st?.fontWeight?.value ?? 400,
        st?.fontSize,
        w.data ?? '',
      ));
    }
    return out;
  }

  /// 允许的字号档位。任何超出这套档位的字号都视为排版失范。
  ///
  /// 用 List 而不是 Set：double 没有原始相等性，const Set<double> 无法求值。
  const allowedSizes = <double>[24.0, 17.0, 15.0, 14.0, 13.0, 12.0, 11.0];

  /// 允许的字重。
  const allowedWeights = <int>[400, 500, 600, 700];

  void expectConforms(
    WidgetTester tester,
    String label, {
    Set<String> exemptTexts = const {},
  }) {
    for (final (weight, size, text) in readStyles(tester)) {
      if (text.isEmpty) continue;
      // AppBar 的默认样式会随主题变化，已在 theme 里显式约束，这里一并检查。
      if (exemptTexts.contains(text)) continue;
      expect(
        allowedWeights.contains(weight),
        isTrue,
        reason: '$label：「$text」字重 $weight 不在允许档位 $allowedWeights',
      );
      if (size != null) {
        expect(
          allowedSizes.contains(size),
          isTrue,
          reason: '$label：「$text」字号 $size 不在允许档位 $allowedSizes',
        );
      }
    }
  }

  testWidgets('发送页字号字重符合规范', (tester) async {
    useDesktopViewport(tester);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const SendPage()),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expectConforms(tester, '发送页');
  });

  testWidgets('接收页字号字重符合规范', (tester) async {
    useDesktopViewport(tester);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const ReceivePage()),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expectConforms(tester, '接收页');
  });

  testWidgets('首页字号字重符合规范', (tester) async {
    useDesktopViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: const Scaffold(body: HomeTab()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expectConforms(tester, '首页');
  });

  testWidgets('确认弹窗的字重左右对称', (tester) async {
    useDesktopViewport(tester);
    final pending = PendingRequest(
      senderName: 'HUAWEI SGT-AL10',
      fileCount: 1,
      totalBytes: 308000,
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
    expectConforms(tester, '确认弹窗');

    // 「拒绝」和「接受」必须同为 wStrong，之前一个是 w500 一个是 w600，
    // 并排放在一起粗细不一样，很显眼。
    int weightOf(String label) => readStyles(tester)
        .firstWhere((r) => r.$3 == label)
        .$1;
    expect(weightOf('拒绝'), weightOf('接受'),
        reason: '两个按钮的字重必须一致');
  });

  testWidgets('AppBar 标题使用主题里的统一样式', (tester) async {
    useDesktopViewport(tester);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const SendPage()),
    );
    await tester.pump(const Duration(milliseconds: 100));

    // AppBar 之前没配主题，走 Flutter 默认（22px / w400），
    // 又大又细，和页面内其他标题不是一个语汇。
    final style = readStyles(tester).firstWhere((r) => r.$3 == '发送');
    expect(style.$1, 600, reason: 'AppBar 标题应为 w600');
    expect(style.$2, 17.0, reason: 'AppBar 标题应为 tTitle');
  });
}

class _TempDirs extends AppDirs {
  _TempDirs() {
    _root = Directory.systemTemp.createTempSync('shiguang_style_');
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
