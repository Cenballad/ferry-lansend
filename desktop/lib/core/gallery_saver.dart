import 'dart:io';

import 'package:path/path.dart' as p;

/// 手机端用 gal 把媒体写进系统相册；桌面没有相册这个概念。
///
/// 这里保留同名接口，行为是"什么也不做，因为文件本来就已经在用户可见目录里了"。
/// 这样做的好处是接收引擎的代码可以几乎原样复用，不需要到处判断平台。
class GallerySaver {
  const GallerySaver();

  static const album = 'Ferry';

  /// 桌面上永远是"已经保存好了"——文件落在接收目录，用户直接能打开。
  Future<String> save(File source, {required bool isVideo}) async {
    return p.basename(source.path);
  }
}

class GallerySaveException implements Exception {
  const GallerySaveException(this.message);
  final String message;
  @override
  String toString() => message;
}
