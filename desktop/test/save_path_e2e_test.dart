import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:shiguang_desktop/core/dirs_desktop.dart';

/// 端到端确认「更改路径」这条链路真的通。
///
/// 上面 [save_path_test] 覆盖了各分支；这里补最贴近真实使用的流程：
/// 默认路径 → 改到一个中文名目录 → 重启 → 还是那个目录。
void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('shiguang_e2e_');
    DesktopPaths.debugBaseOverride = tmp.path;
    // 共享的路径选择是跨测试存活的静态状态，必须每个测试都清掉，
    // 否则前一个用例设的目录会泄漏进来，让后面的断言在错误的起点上跑。
    DesktopDirs.debugResetForTest();
  });

  tearDown(() {
    DesktopPaths.debugBaseOverride = null;
    DesktopDirs.debugResetForTest();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('完整流程：改到中文目录并跨重启保持', () async {
    // 1. 首次启动：默认「下载/Ferry」
    final initial = await DesktopDirs().currentPath();
    expect(p.basename(initial), DesktopDirs.dirName);

    // 2. 用户选了一个中文名目录
    final target = Directory(p.join(tmp.path, '我的接收'))..createSync();
    await DesktopDirs().setRoot(target.path);

    // 3. 引擎持有的另一份实例立刻能看到
    expect(await DesktopDirs().currentPath(), target.path);

    // 4. 重启
    DesktopDirs.debugResetForTest();
    expect(await DesktopDirs().currentPath(), target.path);

    // 5. 配置写在固定位置，内容是 JSON
    final prefs = File(p.join(tmp.path, 'prefs.json'));
    expect(prefs.existsSync(), isTrue);
    final decoded = jsonDecode(prefs.readAsStringSync()) as Map<String, Object?>;
    expect(decoded[kPrefsSaveRootKey], target.path);

    // 6. 收文件时用的目录也应该是新目录
    final media = await DesktopDirs().media();
    expect(media.path, target.path);
  });

  test('目标目录被删掉时会自动重建，不会写入失败', () async {
    final target = Directory(p.join(tmp.path, '临时目录'))..createSync();
    await DesktopDirs().setRoot(target.path);
    target.deleteSync();

    // 下次取目录时应当重建，否则收文件会直接失败
    final resolved = await DesktopDirs().media();
    expect(Directory(resolved.path).existsSync(), isTrue);
    expect(resolved.path, target.path);
  });

  test('引擎持有的实例在改路径后立刻跟着变', () async {
    // 这是用户实际遇到的 bug：左下角改完路径，手机发过来还是存到老位置。
    //
    // 根因是实例字段 _root 的优先级压过了共享值 _rootOverride：
    // 引擎那份实例在首次收文件时就把旧路径缓存住了，之后 setRoot 只更新了
    // 共享值，它自己那份还是旧的。顺序调换后才修好。
    //
    // 这里必须用**两个不同实例**复现，单个实例测不出这个问题。
    // 模拟"引擎持有的那份"：先让它解析一次默认路径，把实例缓存坐实
    final engineDirs = DesktopDirs();
    final oldPath = await engineDirs.media();
    expect(p.basename(oldPath.path), DesktopDirs.dirName);

    // 模拟"界面里点更改路径"：用的是另一个实例
    final target = Directory(p.join(tmp.path, '新位置'))..createSync();
    await DesktopDirs().setRoot(target.path);

    // 引擎那份必须立刻跟着变，否则收到的文件还会落到老目录
    final afterChange = await engineDirs.media();
    expect(afterChange.path, target.path,
        reason: '改完路径后，引擎持有的实例也必须指向新目录');
  });
}
