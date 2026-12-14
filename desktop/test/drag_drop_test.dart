import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:shiguang_desktop/core/dirs_desktop.dart';
import 'package:shiguang_desktop/core/receiver.dart';
import 'package:shiguang_desktop/core/sender.dart';
import 'package:shiguang_desktop/ui/send_page.dart';
import 'package:shiguang_desktop/ui/theme.dart';

/// 电脑端发送页要支持把文件拖进来。
///
/// 用户要求：整块投放区都能接拖放（加号只有 112px，只让它接很难对准），
/// 但**不要鼠标悬停泛色**那种反馈，并且要明说"可拖拽文件"。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('shiguang_drag_');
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

  testWidgets('投放区被 DropTarget 包住，整块都能接拖放', (tester) async {
    await mount(tester);

    final targets = find.byType(DropTarget);
    expect(targets, findsOneWidget, reason: '空状态应当有且只有一个拖放目标');

    // 拖放目标必须覆盖整块投放区，而不是只有中间那个加号。
    final dropRect = tester.getRect(targets);
    final plusIcon = find.byIcon(Icons.add_rounded);
    final plusRect = tester.getRect(plusIcon);

    expect(dropRect.width, greaterThan(plusRect.width * 2),
        reason: '拖放区域应明显大于加号，否则很难对准');
    expect(
      dropRect.contains(plusRect.center),
      isTrue,
      reason: '加号应当在拖放区域内部',
    );
  });

  testWidgets('有「可拖拽文件」标语', (tester) async {
    await mount(tester);
    expect(find.text('可拖拽文件'), findsOneWidget);
  });

  testWidgets('常态提示仍指向加号', (tester) async {
    await mount(tester);
    expect(find.text('点击加号选择文件'), findsOneWidget);
    expect(find.text('松开即可发送'), findsNothing);
  });

  testWidgets('拖入文件后发送队列里出现这些文件', (tester) async {
    await mount(tester);

    // testWidgets 里的真实文件 IO 必须放进 runAsync，否则虚拟时钟不推进、
    // await 永远不返回（这个坑踩过一次，会卡到超时）。
    await tester.runAsync(() async {
      final a = File(p.join(tmp.path, 'IMG_0001.jpg'))
        ..writeAsBytesSync(List<int>.filled(256, 1));
      final b = File(p.join(tmp.path, 'report.pdf'))
        ..writeAsBytesSync(List<int>.filled(256, 2));

      await SendEngine.instance.addPicked([
        PickedFile(a.path, name: 'IMG_0001.jpg'),
        PickedFile(b.path, name: 'report.pdf'),
      ]);
    });
    await tester.pump();

    final names = SendEngine.instance.state.items
        .map((e) => e.entry.name)
        .toList();
    expect(names, containsAll(['IMG_0001.jpg', 'report.pdf']),
        reason: '拖入的文件必须原样进入发送队列，名字不能被改');
  });

  testWidgets('已有文件时仍保留页面级投放区，并能继续追加', (tester) async {
    await tester.runAsync(() async {
      final a = File(p.join(tmp.path, 'first.jpg'))
        ..writeAsBytesSync(List<int>.filled(128, 7));
      await SendEngine.instance.addPicked([PickedFile(a.path, name: 'first.jpg')]);
    });
    await mount(tester);

    // 空状态的那块大投放区已经被摘要卡替换，但页面级的投放区必须还在，
    // 否则第二次拖动就没地方落。
    expect(find.byType(DropTarget), findsOneWidget,
        reason: '有文件之后仍要能接住拖放');
    expect(find.text('还有文件？继续拖进来，会追加到这一批'), findsOneWidget,
        reason: '必须明确告诉用户还能继续拖');

    await tester.runAsync(() async {
      final b = File(p.join(tmp.path, 'second.pdf'))
        ..writeAsBytesSync(List<int>.filled(128, 9));
      await SendEngine.instance.addPicked([PickedFile(b.path, name: 'second.pdf')]);
    });
    await tester.pump();

    final names = SendEngine.instance.state.items
        .map((e) => e.entry.name)
        .toList();
    expect(names, containsAll(['first.jpg', 'second.pdf']),
        reason: '第二批文件要追加进同一批，而不是替换掉第一批');
    expect(names.length, 2);
  });
}

class _TempDirs extends AppDirs {
  _TempDirs(this._root);

  final String _root;

  Directory _sub(String name) {
    final d = Directory(p.join(_root, name));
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
