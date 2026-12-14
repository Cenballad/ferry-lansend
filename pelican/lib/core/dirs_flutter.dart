import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'dirs.dart';

/// Production storage: app-private support dir for state, documents dir for
/// finished media (which is what shows up in Files and in backups).
class FlutterDirs extends AppDirs {
  FlutterDirs();
  @override
  Future<Directory> support() => getApplicationSupportDirectory();

  @override
  Future<Directory> documents() => getApplicationDocumentsDirectory();

  // Android 的 documents 目录在应用私有区内，文件管理器看不到。
  // 外部存储目录（Android/data/<包名>/files）是可见的，非媒体文件放这里。
  @override
  Future<Directory> externalRoot() async {
    if (Platform.isAndroid) {
      final dir = await getExternalStorageDirectory();
      if (dir != null) return dir;
    }
    return getApplicationDocumentsDirectory();
  }
}
