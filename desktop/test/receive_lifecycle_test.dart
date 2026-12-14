import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:shiguang_desktop/core/dirs_desktop.dart';
import 'package:shiguang_desktop/core/receiver.dart';
import 'package:shiguang_desktop/ui/receive_page.dart';
import 'package:shiguang_desktop/ui/theme.dart';

/// 接收引擎的"寿命"归谁管（电脑端）。
///
/// 背景：界面上长期写着「请对方停留在接收页」。这句话在 v0.5.8 之后已经不成立
/// ——接收引擎在应用启动时就起来了，停在哪个页面都该能被搜到，窗口缩进托盘也算。
/// 但电脑端 `ReceivePage.dispose()` 里还在 `_engine.stop()`：用户进一次接收页
/// 再返回首页，整机就再也搜不到了。**文案没错，是行为错了**，两处必须一起改。
///
/// 这里用替身引擎盯住"页面会不会去停引擎"这件事：真正的 UDP 探测在
/// discoverable_protocol_test 里已经验证过，这条只管寿命归属，
/// 所以不需要真 socket（testWidgets 的假时钟里真 IO 会卡死）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('shiguang_life_');
  });

  tearDown(() {
    ReceiveEngine.instance = null;
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  testWidgets('离开接收页时不能停掉接收引擎', (tester) async {
    final spy = _SpyEngine(dirs: _FixedDirs(root.path));
    ReceiveEngine.instance = spy;

    tester.view.physicalSize = const Size(2080, 1400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.build(), home: const ReceivePage()),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(spy.stopCalls, 0, reason: '刚打开接收页就把引擎停了？');

    // 等价于用户点了返回：接收页被销毁。
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(),
        home: const Scaffold(body: Text('首页')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      spy.stopCalls,
      0,
      reason: '离开接收页就把引擎停了——这正是界面上「请对方停留在接收页」'
          '那句话的来历。接收引擎归应用级管，页面只能在 dispose 里退订状态流。',
    );
  });
}

/// 记录 stop 调用次数的替身：真引擎会去绑 47821/47822，测试里不需要。
class _SpyEngine extends ReceiveEngine {
  _SpyEngine({required super.dirs}) : super(port: 0, discoveryPort: 0);

  int stopCalls = 0;

  @override
  Future<void> start({String? deviceName}) async {}

  @override
  Future<void> stop() async {
    stopCalls++;
  }
}

/// 固定到临时目录的 AppDirs。
class _FixedDirs extends AppDirs {
  _FixedDirs(this._root);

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
}
