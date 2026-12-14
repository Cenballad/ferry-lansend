import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:shiguang_desktop/core/dirs_desktop.dart';

/// 自定义保存路径。
///
/// 用户要求：首页左下角「接收目录」改名为「文件保存路径」，旁边加「更改路径」。
/// 除了界面，真正要保证的是三件事：
///   1. 选完的路径要落盘，重启还在；
///   2. 同一进程里多处 new 出来的 DesktopDirs 必须看到同一个值
///      （引擎那份不能还是旧目录）；
///   3. 配置**不能**存在可变的接收目录里，否则改完路径就读不到自己。
void main() {
  late Directory tmp;
  late Directory configRoot;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('shiguang_paths_');
    configRoot = Directory(p.join(tmp.path, 'config'))..createSync();
    // 把配置根指到临时目录，别碰真实的 %APPDATA%\Ferry。
    DesktopPaths.debugBaseOverride = configRoot.path;
  });

  tearDown(() {
    DesktopPaths.debugBaseOverride = null;
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  File prefsFile() => File(p.join(configRoot.path, 'prefs.json'));

  test('配置目录独立于接收目录', () {
    // 回归防线：早先 prefs.json 存在 <接收目录>/.shiguang 下，
    // 用户一改接收目录，配置就找不到了，改的路径等于白改。
    expect(DesktopPaths.appFolder, 'Ferry');
    expect(kPrefsSaveRootKey, 'saveRoot');
  });

  test('未设置时用默认目录，名为「Ferry」', () async {
    final path = await DesktopDirs().currentPath();
    expect(path, isNotEmpty);
    expect(p.basename(path), DesktopDirs.dirName);
  });

  test('setRoot 落盘，新实例（模拟重启/引擎那份）都能看到', () async {
    final target = Directory(p.join(tmp.path, 'my_saves'))..createSync();

    await DesktopDirs().setRoot(target.path);

    // 模拟「引擎持有的另一份实例」
    expect(await DesktopDirs().currentPath(), target.path,
        reason: '换实例后必须拿到刚选的路径，否则收到的文件还会落到旧目录');

    // 模拟「重启」：清掉进程内缓存，重新从文件读
    DesktopDirs.debugResetForTest();
    expect(await DesktopDirs().currentPath(), target.path,
        reason: '路径必须持久化，重启后仍然生效');

    // 配置真的写在固定位置，而不是接收目录里
    expect(prefsFile().existsSync(), isTrue);
    final decoded = jsonDecode(prefsFile().readAsStringSync()) as Map;
    expect(decoded[kPrefsSaveRootKey], target.path);
  });

  test('改路径不会冲掉别的偏好', () async {
    prefsFile().writeAsStringSync(jsonEncode({'firewallTipDismissed': true}));

    final target = Directory(p.join(tmp.path, 'saves2'))..createSync();
    await DesktopDirs().setRoot(target.path);

    final decoded =
        jsonDecode(prefsFile().readAsStringSync()) as Map<String, Object?>;
    expect(decoded['firewallTipDismissed'], isTrue,
        reason: '写路径是「改一条」，不能把整个文件覆盖掉');
    expect(decoded[kPrefsSaveRootKey], target.path);
  });

  test('resetRoot 回到默认并清掉记录', () async {
    final target = Directory(p.join(tmp.path, 'saves3'))..createSync();
    await DesktopDirs().setRoot(target.path);
    expect(await DesktopDirs().currentPath(), target.path);

    await DesktopDirs().resetRoot();
    DesktopDirs.debugResetForTest();

    expect(p.basename(await DesktopDirs().currentPath()), DesktopDirs.dirName);
    final decoded = jsonDecode(prefsFile().readAsStringSync()) as Map;
    expect(decoded.containsKey(kPrefsSaveRootKey), isFalse);
  });
}
