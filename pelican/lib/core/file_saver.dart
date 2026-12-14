import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'dirs.dart';
import 'protocol.dart';

/// 把非媒体文件交付到用户能找到的位置。
///
/// 历史包袱：安卓 10+ 起应用不能随意往公共目录写文件。早先这里退而求其次，
/// 写进「应用专属外部目录」`Android/data/<包名>/files`，**并在注释里断言它
/// 在文件管理器里可见**——那个假设在 Android 11 就失效了，该目录被系统
/// 禁止访问，文件还在手机上但用户翻遍文件管理器都找不到。
///
/// 现在改走系统 MediaStore，文件出现在 `Download/Ferry/`，
/// 系统文件管理器、电脑连 USB 都能看到，Android 10+ 免权限。
/// 真正落盘的那几步在 MainActivity.kt 里（约 40 行），
/// 用一条 MethodChannel 调用，不引入第三方插件。
///
/// 私有目录仍保留一份，作为落盘保证和历史页缩略图的数据源——
/// 公共目录写入万一失败，数据也不会丢。
class FileSaver {
  const FileSaver(this._dirs);

  final AppDirs _dirs;

  /// 下载目录下给用户看的子文件夹名。
  static const album = 'Ferry';

  static const _channel = MethodChannel('com.ember.relay/save');

  /// 保存到用户可见的位置。成功返回 true。
  Future<bool> save(File source, {required FileKind kind}) async {

    if (Platform.isAndroid) {
      final ok = await _saveToDownloads(source, kind);
      if (ok) return true;
      // 公共目录写入失败时退回老路径：文件在 App 内是安全的，
      // 只是用户需要在应用里查看。不要因为一步失败就丢数据。
    }
    return _saveViaCopy(source);
  }

  /// 通过原生通道写进 `Download/Ferry/`。
  Future<bool> _saveToDownloads(File source, FileKind kind) async {
    try {
      final ok = await _channel.invokeMethod<bool>('saveToDownloads', {
        'path': source.path,
        'name': p.basename(source.path),
        'mime': _mimeOf(kind, p.basename(source.path)),
      });
      return ok ?? false;
    } on Object {
      return false;
    }
  }

  static String _mimeOf(FileKind kind, String name) {
    switch (kind) {
      case FileKind.document:
        return 'application/pdf';
      case FileKind.archive:
        return 'application/zip';
      case FileKind.apk:
        return 'application/vnd.android.package-archive';
      case FileKind.audio:
        return 'audio/*';
      case FileKind.image:
        return 'image/*';
      case FileKind.video:
        return 'video/*';
      case FileKind.other:
        // 让系统按扩展名判断更靠谱，别硬塞一个不准的 type。
        final ext = p.extension(name).replaceFirst('.', '').toLowerCase();
        return ext.isEmpty ? 'application/octet-stream' : 'application/$ext';
    }
  }

  /// 老路子：直接复制到「应用专属外部目录」。
  ///
  /// 在 Android 11+ 上这个位置用户看不到，只作为原生通道失败时的兜底；
  /// 桌面端则正好是普通文件夹，行为正常。
  Future<bool> _saveViaCopy(File source) async {
    final dest = await _visibleDir();
    if (dest == null) return false;
    try {
      final name = await _uniqueName(dest, p.basename(source.path));
      await source.copy(p.join(dest.path, name));
      return true;
    } on Object {
      return false;
    }
  }

  Future<Directory?> _visibleDir() async {
    try {
      final external = await _externalRoot();
      if (external == null) return null;
      final dir = Directory(p.join(external.path, album));
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    } on Object {
      return null;
    }
  }

  Future<Directory?> _externalRoot() async {
    try {
      return await _dirs.externalRoot();
    } on Object {
      return null;
    }
  }

  /// 同名文件不覆盖，追加序号。
  static Future<String> _uniqueName(Directory dir, String name) async {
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

/// 给界面用的一句话：这个文件到底存在哪了。
///
/// 改成公共下载目录之后，非媒体文件确实能被文件管理器看到了，
/// 文案就不能再笼统写"已保存"——用户需要知道去哪个文件夹找。
String savedLocationText({
  required FileKind kind,
  required bool inGallery,
  required String? error,
}) {
  if (!inGallery) {
    return error ?? '只存在 App 内，没进公共目录';
  }
  switch (kind) {
    case FileKind.image:
    case FileKind.video:
      return '已存入相册「${FileSaver.album}」';
    case FileKind.audio:
    case FileKind.document:
    case FileKind.archive:
    case FileKind.apk:
    case FileKind.other:
      return '已保存到 下载/${FileSaver.album}';
  }
}
