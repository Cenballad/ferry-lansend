import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ferry/core/dirs.dart';
import 'package:ferry/core/receiver.dart';
import 'package:ferry/core/sender.dart';
import 'package:ferry/ui/receive_page.dart';
import 'package:ferry/ui/send_page.dart';
import 'package:ferry/ui/shell.dart';
import 'package:ferry/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// 只用于出图的临时用例：把页面渲染成 PNG，跑完即删。
/// 运行：flutter test test/_ui_shots_test.dart
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late _Dirs dirs;

  setUpAll(() async {
    // 真字形：测试环境默认没有可用字体，不加载的话中文全是方块。
    await _loadFont('Deng', r'C:\Windows\Fonts\Deng.ttf');
    await _loadFont(
      'MaterialIcons',
      r'C:\DevEnv\build-home\flutter\bin\cache\artifacts\material_fonts\materialicons-regular.otf',
    );
    // 地址/端口用的是 monospace 家族；测试环境没有这个家族，
    // 不塞一份进去 IP 会渲染成黑方块。
    await _loadFont('monospace', r'C:\Windows\Fonts\Deng.ttf');

  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ferry_shots_');
    dirs = _Dirs(tmp.path);
    SendEngine.instance = SendEngine(dirs: dirs);
    ReceiveEngine.instance = ReceiveEngine(dirs: dirs, port: 0);
    await ReceiveEngine.instance.start(deviceName: 'Redmi 2511FRT34C');
  });

  tearDown(() async {
    // 恢复全局绘制开关，否则 flutter_test 会判定测试污染了调试变量。
    debugDisableShadows = true;
    await ReceiveEngine.instance.stop();
    try {
      await tmp.delete(recursive: true);
    } on Object {
      // best effort
    }
  });

  testWidgets('home', (tester) async {
    await _shoot(tester, const ShellPage(), '01-home');
  });

  testWidgets('send-empty', (tester) async {
    await _shoot(tester, const SendPage(), '02-send-empty');
  });

  testWidgets('send-with-file', (tester) async {
    await tester.runAsync(() async {
      final f = File(p.join(tmp.path, 'Screenshot_2026-12-12-10-03-44.jpg'))
        ..writeAsBytesSync(List<int>.filled(312000, 7));
      await SendEngine.instance
          .addPicked([PickedFile(f.path, name: 'Screenshot_2026-12-12-10-03-44.jpg')]);
    });
    await _shoot(tester, const SendPage(), '03-send-with-file');
  });

  testWidgets('receive', (tester) async {
    await _shoot(tester, const ReceivePage(), '04-receive');
  });

}

Future<void> _loadFont(String family, String path) async {
  final bytes = File(path).readAsBytesSync();
  final loader = FontLoader(family)
    ..addFont(Future<ByteData>.value(ByteData.view(bytes.buffer)));
  await loader.load();
}

Future<void> _shoot(WidgetTester tester, Widget page, String name) async {
  tester.view.physicalSize = const Size(1179, 2562);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);

  final key = GlobalKey();
  final theme = AppTheme.light();
  final withFont = theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: 'Deng'),
    // AppBar 的标题样式是独立的一份，不会继承 textTheme 的字体，
    // 不单独指定的话标题会渲染成方块。
    appBarTheme: theme.appBarTheme.copyWith(
      titleTextStyle:
          theme.appBarTheme.titleTextStyle?.copyWith(fontFamily: 'Deng'),
    ),
  );
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: withFont,
    home: RepaintBoundary(key: key, child: page),
  ));
  // 只在渲染期间关掉"禁用阴影"，出图后立刻恢复，否则测试会判定污染了调试变量。
  debugDisableShadows = false;
  await tester.pump(const Duration(milliseconds: 300));
  // 有些页面要读真实文件/网卡（收件列表、首页环境条），
  // 只推虚拟时钟等不到；给一段真实时间再回到虚拟时钟。
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2500)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));

  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 3.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final out = File(p.join(r'C:\APP\Agent\Ferry\docs\ui-shots', '$name.png'));
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(data!.buffer.asUint8List());
  });
  debugDisableShadows = true;
}

class _Dirs extends AppDirs {
  _Dirs(this.root);

  final String root;

  Directory _sub(String name) {
    final d = Directory(p.join(root, name));
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  @override
  Future<Directory> support() async => _sub('support');

  @override
  Future<Directory> documents() async => _sub('documents');

  @override
  Future<Directory> externalRoot() async => _sub('external');

  @override
  Future<Directory> outgoing() async => _sub('outgoing');
}




