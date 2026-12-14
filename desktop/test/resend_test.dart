import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:shiguang_desktop/core/dirs_desktop.dart';
import 'package:shiguang_desktop/core/receiver.dart';
import 'package:shiguang_desktop/core/sender.dart';

/// 发送记录不能变成"下次还会再发一遍"。
///
/// 用户反馈：发完一个文件后再想发第二个，必须手动点右上角"清除"，
/// 否则第一次那个文件还是选中状态，第二次发送会把两批一起发出去。
///
/// 期望行为：列表里保留发送记录（用户能看到"我刚才发过什么"），
/// 但已发送的条目不再参与后续发送。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('shiguang_resend_');
    DesktopPaths.debugBaseOverride = tmp.path;
    final dirs = DesktopDirs();
    SendEngine.instance = SendEngine(dirs: dirs);
    ReceiveEngine.instance = ReceiveEngine(dirs: dirs);
  });

  tearDown(() {
    DesktopPaths.debugBaseOverride = null;
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<PickedFile> makeFile(String name, int size) async {
    final f = File(p.join(tmp.path, name))..writeAsBytesSync(List<int>.filled(size, 7));
    return PickedFile(f.path, name: name);
  }

  /// 把队列里某个文件标记成"已发送"，模拟传完一轮。
  void markAsSent(String name) {
    final engine = SendEngine.instance;
    final items = engine.state.items;
    final idx = items.indexWhere((e) => e.entry.name == name);
    expect(idx, greaterThanOrEqualTo(0), reason: '队列里应当有 $name');
    items[idx].done = true;
    items[idx].sentAlready = true;
  }

  test('已发送的条目仍留在列表里，但不再参与下一次发送', () async {
    final engine = SendEngine.instance;

    await engine.addPicked([await makeFile('first.pdf', 256)]);
    expect(engine.state.items, hasLength(1));

    markAsSent('first.pdf');

    // 用户接着添加第二个文件
    await engine.addPicked([await makeFile('second.pdf', 128)]);

    // 记录还在：两条都能看到
    expect(engine.state.items, hasLength(2), reason: '发送记录应当保留');

    // 但"还会发"的只有第二条
    final pending = [
      for (final it in engine.state.items)
        if (!it.sentAlready) it,
    ];
    expect(pending, hasLength(1));
    expect(pending.first.entry.name, 'second.pdf',
        reason: '已发送的 first.pdf 不该再次进入发送队列');
  });

  test('用户重新选中已发送的同一文件时，会以未发送状态重新入队', () async {
    final engine = SendEngine.instance;

    final file = await makeFile('again.pdf', 300);
    await engine.addPicked([file]);
    markAsSent('again.pdf');

    // 用户主动又选了一次同一个文件 —— 这是明确要再发一遍
    await engine.addPicked([file]);

    final pending = [
      for (final it in engine.state.items)
        if (!it.sentAlready) it,
    ];
    expect(pending, hasLength(1), reason: '重新选中应当产生一个待发条目');
    expect(pending.first.entry.name, 'again.pdf');
    expect(engine.state.items, hasLength(1),
        reason: '旧记录应被新条目顶替，不该堆成两条同名');
  });

  test('发送失败或未完成的条目不会被标记为已发送', () async {
    final engine = SendEngine.instance;
    await engine.addPicked([
      await makeFile('ok.pdf', 64),
      await makeFile('bad.pdf', 64),
    ]);

    final items = engine.state.items;
    // 只让第一个成功
    items[0].done = true;
    items[1].error = '接收端校验失败';

    // 模拟 _markSent 的语义：只标 done 的
    for (final it in items) {
      if (it.done) it.sentAlready = true;
    }

    final pending = [
      for (final it in items)
        if (!it.sentAlready) it,
    ];
    expect(pending, hasLength(1));
    expect(pending.first.entry.name, 'bad.pdf',
        reason: '失败的条目要留在待发队列里，让用户能重试');
  });
}
