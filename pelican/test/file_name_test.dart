import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:ferry/core/dirs.dart';
import 'package:ferry/core/receiver.dart';
import 'package:ferry/core/sender.dart';

/// 文件名必须在 A→B 传输过程中保持不变。
///
/// 用户反馈：传过去的照片名字变了（IMG_xxx / screenshot_xxx 变成了别的东西）。
/// 根因有两层：
///   1. 选择器给的路径是缓存副本，只从路径推名字会拿到插件生成的占位名
///      （image_picker 拿不到 display name 时直接叫 image_picker.jpg）；
///   2. 接收端把文件全摊在媒体目录同一层，第二次收同名文件就被改成
///      `名字 (1).jpg`，写进相册的也就跟着变。
///
/// 这里锁死：显式传入的名字要原样出现在发送条目和接收落盘上。
void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('shiguang_name_');
    final dirs = _TempDirs(tmp.path);
    SendEngine.instance = SendEngine(dirs: dirs);
    ReceiveEngine.instance = ReceiveEngine(dirs: dirs);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('显式传入的名字优先于路径里的缓存名', () async {
    // 模拟选择器的缓存文件：磁盘上叫 image_picker.jpg，用户看到的是 IMG_0001.jpg
    final cacheDir = Directory(p.join(tmp.path, 'cache'))
      ..createSync(recursive: true);
    final cached = File(p.join(cacheDir.path, 'image_picker.jpg'))
      ..writeAsBytesSync(List<int>.filled(1024, 7));

    await SendEngine.instance.addPicked([
      PickedFile(cached.path, name: 'IMG_20261019_163845.jpg'),
    ]);

    final items = SendEngine.instance.state.items;
    expect(items, hasLength(1));
    expect(
      items.first.entry.name,
      'IMG_20261019_163845.jpg',
      reason: '发送条目必须用用户看到的原始名，不能用缓存路径的基名',
    );
  });

  test('没给名字时退回路径基名', () async {
    final f = File(p.join(tmp.path, 'screenshot_20261019.jpg'))
      ..writeAsBytesSync(List<int>.filled(64, 1));

    await SendEngine.instance.addPaths([f.path]);

    expect(SendEngine.instance.state.items.first.entry.name,
        'screenshot_20261019.jpg');
  });

  test('带路径分隔符的名字会被净化，不会写到子目录里', () async {
    final f = File(p.join(tmp.path, 'src.jpg'))
      ..writeAsBytesSync(List<int>.filled(64, 2));

    await SendEngine.instance.addPicked([
      PickedFile(f.path, name: '../../evil/photo.jpg'),
    ]);

    final name = SendEngine.instance.state.items.first.entry.name;
    expect(name, 'photo.jpg', reason: '只保留最后一段，不能把路径带进去');
  });

  test('接收端把文件放进以 id 命名的子目录，同名的第二次传输也不改文件名', () async {
    final dirs = _TempDirs(tmp.path);
    final receiver = ReceiveEngine.instance;

    // 同一个名字、不同内容 → 不同 id → 各自独立子目录
    for (final tag in [1, 2]) {
      final part = File(p.join(tmp.path, 'part$tag'))
        ..writeAsBytesSync(List<int>.filled(128, tag));
      final target = await receiver.debugMoveIntoPlace(
        part,
        await dirs.media(),
        'IMG_0001.jpg',
        'id$tag',
      );
      expect(p.basename(target.path), 'IMG_0001.jpg',
          reason: '第 $tag 次接收也应保持原名，不能出现 (1) 后缀');
      expect(p.basename(p.dirname(target.path)), 'id$tag',
          reason: '文件应落在以 id 命名的子目录里');
    }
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
}
