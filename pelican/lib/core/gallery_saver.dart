import 'dart:io';

import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;

import 'dirs.dart';

/// 把收到的文件真正放进系统相册。
///
/// 这是整个 App 最容易被误解的一块：gal 在 Android 10+ 走 MediaStore，
/// **完全不需要申请任何权限**，也不会弹窗。所以"没问我要权限"是正常的，
/// 但如果没调 [save]，文件就只是躺在 App 私有目录里，用户永远看不到。

class GallerySaver {
  const GallerySaver();

  /// 相册里显示的分组名。
  static const album = 'Ferry';

  /// 把 [source] 存进相册。
  ///
  /// 成功返回相册内的标识（gal 不返回路径，这里回传原文件名供界面显示）；
  /// 失败抛出带可读原因的 [GallerySaveException]。
  Future<String> save(File source, {required bool isVideo}) async {
    final name = p.basename(source.path);


    // 先把权限状态查清楚，失败时能告诉用户到底哪一步不行，
    // 而不是抛一个 "Failed" 让人猜。
    try {
      final hasAccess = await Gal.hasAccess(toAlbum: true);
      if (!hasAccess) {
        final granted = await Gal.requestAccess(toAlbum: true);
        if (!granted) {
          throw GallerySaveException('没有相册写入权限，请到系统设置里开启');
        }
      }
    } on GalException catch (e) {
      throw GallerySaveException(_describe(e));
    }

    try {
      if (isVideo) {
        await Gal.putVideo(source.path, album: album);
      } else {
        await Gal.putImage(source.path, album: album);
      }
      return name;
    } on GalException catch (e) {
      throw GallerySaveException(_describe(e));
    } on Object catch (e) {
      throw GallerySaveException('保存到相册失败：$e');
    }
  }

  static String _describe(GalException e) {
    switch (e.type) {
      case GalExceptionType.accessDenied:
        return '相册权限被拒绝';
      case GalExceptionType.notEnoughSpace:
        return '手机存储空间不足';
      case GalExceptionType.notSupportedFormat:
        return '这个格式相册不支持';
      case GalExceptionType.unexpected:
        return '相册写入异常';
    }
  }
}

class GallerySaveException implements Exception {
  const GallerySaveException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// App 私有目录里的素材也算"落盘了"，但用户看不见。
/// 这个函数给界面用：告诉用户文件到底在哪。
class StorageLocations {
  StorageLocations(this.dirs);

  final AppDirs dirs;

  /// 私有媒体目录（收到但还没进相册、或者进相册失败的兜底位置）。
  Future<Directory> privateMedia() => dirs.media();
}
