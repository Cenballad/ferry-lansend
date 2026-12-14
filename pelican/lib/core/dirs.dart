import 'dart:io';

/// Where Ferry keeps its files.
///
/// Abstracted so the transfer engines can run headlessly under `dart test`
/// without dragging in Flutter plugins.
abstract class AppDirs {
  /// Private app storage: resume spools and the received-file index.
  Future<Directory> support();

  /// App documents: the finished media files.
  Future<Directory> documents();

  /// Partial downloads waiting for a resume offset.
  Future<Directory> spool() async => ensureDir(await support(), 'incoming');

  /// Copies of picked files, so the sender survives the picker's cache being
  /// reaped between connection drops.
  Future<Directory> outgoing() async => ensureDir(await support(), 'outgoing');

  /// Finished media, grouped in one album-like folder.
  Future<Directory> media() async => ensureDir(await documents(), 'Ferry');

  /// 用户能在文件管理器里看到的落点。
  ///
  /// Android 上是应用专属外部目录（Android/data/<包名>/files），
  /// 其它平台就是用户文档目录。非媒体文件接收后需要复制到这里。
  Future<Directory> externalRoot() => documents();

  /// The receive history, one JSON object per line.
  Future<File> indexPath() async {
    final base = await support();
    return File('${base.path}${Platform.pathSeparator}index.jsonl');
  }
}

Future<Directory> ensureDir(Directory parent, String name) async {
  final dir = Directory('${parent.path}${Platform.pathSeparator}$name');
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

/// Fixed-directory implementation, used by tests and any non-Flutter host.
class FixedDirs extends AppDirs {
  FixedDirs(this.root);

  final String root;

  @override
  Future<Directory> support() => _sub('support');

  @override
  Future<Directory> documents() => _sub('documents');

  Future<Directory> _sub(String name) async {
    final dir = Directory('$root${Platform.pathSeparator}$name');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }
}
