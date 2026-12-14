import 'dart:io';

import 'package:path/path.dart' as p;

import 'dirs_desktop.dart';
import 'protocol.dart';

/// 非媒体文件的落点。
///
/// 桌面上这件事简单得多：文件本来就在用户可见的接收目录里，
/// 不需要像 Android 那样再复制一份到公共目录。
class FileSaver {
  const FileSaver(this._dirs);

  final AppDirs _dirs;

  /// 桌面端返回 true 表示"文件在用户可见位置"，这是恒成立的。
  Future<bool> save(File source, {required FileKind kind}) async {
    return true;
  }

  Future<Directory?> visibleDir() async {
    try {
      return await _dirs.documents();
    } on Object {
      return null;
    }
  }

  static Future<String> uniqueName(Directory dir, String name) async {
    final target = File(p.join(dir.path, name));
    if (!await target.exists()) return name;
    final stem = p.basenameWithoutExtension(name);
    final ext = p.extension(name);
    var n = 1;
    while (await File(p.join(dir.path, '$stem ($n)$ext')).exists()) {
      n++;
    }
    return '$stem ($n)$ext';
  }
}

class FileSaveException implements Exception {
  const FileSaveException(this.message);
  final String message;
  @override
  String toString() => message;
}
