import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

/// 偏好里记录「保存路径」用的键。
///
/// 放在这里而不是 prefs.dart，是为了避免两个文件互相 import：
/// 目录模块要读这条配置，偏好模块要用目录模块的固定路径。
const String kPrefsSaveRootKey = 'saveRoot';

/// 桌面端的固定路径。
///
/// **配置目录必须和接收目录分开**：接收目录现在可以由用户改，
/// 如果配置还存在接收目录里（早先就是 `.shiguang/prefs.json`），
/// 一旦用户改了路径，下次启动就会去新目录找配置——找不到，
/// 然后退回默认路径，用户改的设置等于白改。
class DesktopPaths {
  DesktopPaths._();

  /// AppData 下给本应用用的文件夹名。
  static const appFolder = 'Ferry';

  /// 测试用：把配置根目录指到别处，避免污染真实用户配置。
  /// 生产代码不要设置它。
  static String? debugBaseOverride;

  /// 固定的配置目录：`%APPDATA%\Ferry`。
  static Future<Directory> appData() async {
    final override = debugBaseOverride;
    if (override != null) {
      final dir = Directory(override);
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }

    final appData = Platform.environment['APPDATA'];
    final userProfile = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;

    final base = (appData != null && appData.isNotEmpty)
        ? Directory(appData)
        : Directory(p.join(userProfile, 'AppData', 'Roaming'));

    final dir = Directory(p.join(base.path, appFolder));
    try {
      if (!await dir.exists()) await dir.create(recursive: true);
    } on Object {
      // 建不出来就退回用户主目录，至少别让整个 App 起不来。
      final fallback = Directory(p.join(userProfile, '.$appFolder'));
      if (!await fallback.exists()) await fallback.create(recursive: true);
      return fallback;
    }
    return dir;
  }

  /// 偏好文件：`%APPDATA%\Ferry\prefs.json`。
  static Future<File> prefsFile() async {
    final dir = await appData();
    return File(p.join(dir.path, 'prefs.json'));
  }
}

/// 桌面端的存储布局。
///
/// 与手机端的差别只有两点，但这正是当初把 AppDirs 抽象出来的价值：
///   * 桌面上没有"应用私有目录"这种沙箱概念，一律用用户可见的文件夹；
///   * 桌面没有相册，收到的图片和文档一样，都只是文件。
///
/// 接收目录默认放在「下载/Ferry」，用户可以在首页左下角改到别处。
class DesktopDirs extends AppDirs {
  // 保持公开参数名 `root` 而不是 `_root`：调用方不应该看到私有字段名。
  DesktopDirs({String? root}) : _root = root; // ignore: prefer_initializing_formals

  /// 接收目录。为空时在首次使用时懒加载（先看用户设置，再退回默认）。
  String? _root;

  /// 同一个进程里共享用户选择。
  ///
  /// `DesktopDirs()` 在多处被直接 new 出来（导航栏、偏好加载、传输引擎），
  /// 如果只存在实例字段上，用户在设置里改完路径，引擎那份还是旧的。
  static String? _rootOverride;

  /// 接收目录名。单独抽出来，避免各处硬编码中文导致的编码问题。
  static const dirName = 'Ferry';

  /// 下载目录。优先用系统的 Downloads，拿不到就退回用户主目录。
  static Future<Directory> _downloads() async {
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;

    final candidates = <String>[
      p.join(home, 'Downloads'),
      p.join(home, '下载'),
      home,
    ];
    for (final c in candidates) {
      try {
        final d = Directory(c);
        if (await d.exists()) return d;
      } on Object {
        continue;
      }
    }
    return Directory(home);
  }

  /// 测试用：清掉进程内缓存，模拟「重启后重新读配置」。
  @visibleForTesting
  static void debugResetForTest() {
    _rootOverride = null;
  }

  /// 启动时先把用户设置读进来，保证之后所有 `DesktopDirs()` 都一致。
  ///
  /// 在 `main()` 里 await 一次即可；不调用也能工作（首次取目录时会自动读），
  /// 只是入口处显式初始化能让"路径是谁"这件事更确定。
  static Future<void> restore() async {
    if (_rootOverride != null) return;
    _rootOverride = await _readSavedRoot();
  }

  Future<Directory> rootDir() async {
    // 共享值优先，实例缓存只作兜底。
    //
    // 顺序反过来的话会出真 bug：引擎持有的那个实例在首次收文件时就把
    // `_root` 缓存成了当时的目录；用户之后在设置里改路径，只更新了
    // `_rootOverride`，这个实例的 `_root` 还是旧值——于是界面显示新路径，
    // 文件却继续落到老位置。
    final cached = _rootOverride ?? _root;
    if (cached != null) {
      final dir = Directory(cached);
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }

    // 进程内还没读过设置：读一次，读到就用它。
    final saved = await _readSavedRoot();
    if (saved != null) {
      _rootOverride = saved;
      final dir = Directory(saved);
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }

    final base = await _downloads();
    final dir = Directory(p.join(base.path, dirName));
    if (!await dir.exists()) await dir.create(recursive: true);
    _root = dir.path;
    return dir;
  }

  /// 当前实际使用的接收目录路径（不创建目录）。
  Future<String> currentPath() async => (await rootDir()).path;

  /// 改写接收目录（用户在首页点「更改路径」后调用）。
  ///
  /// 会落盘，下次启动仍然生效。
  Future<void> setRoot(String path) async {
    final dir = Directory(path);
    if (!await dir.exists()) await dir.create(recursive: true);
    // 只维护共享值这一份真相；实例缓存清掉，免得两份状态打架。
    _rootOverride = dir.path;
    _root = null;
    await _writeSavedRoot(dir.path);
  }

  /// 回到默认的「下载/Ferry」。
  Future<void> resetRoot() async {
    _root = null;
    _rootOverride = null;
    await _writeSavedRoot(null);
  }

  static Future<String?> _readSavedRoot() async {
    try {
      final file = await DesktopPaths.prefsFile();
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return null;
      final v = decoded[kPrefsSaveRootKey];
      return v is String && v.isNotEmpty ? v : null;
    } on Object {
      return null;
    }
  }

  /// 只改自己这一条，不覆盖整个文件——prefs.json 里还有别的开关。
  static Future<void> _writeSavedRoot(String? path) async {
    try {
      final file = await DesktopPaths.prefsFile();
      Map<String, Object?> data = <String, Object?>{};
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) data = decoded.cast<String, Object?>();
      }
      if (path == null) {
        data.remove(kPrefsSaveRootKey);
      } else {
        data[kPrefsSaveRootKey] = path;
      }
      await file.writeAsString(jsonEncode(data), flush: true);
    } on Object {
      // 写不下只影响"下次启动是否记得"，本次会话已经改好了。
    }
  }

  @override
  Future<Directory> support() async {
    // 索引和暂存放在接收目录下的隐藏子目录里，用户不会误删一半，
    // 也不会污染主列表。
    final root = await rootDir();
    final dir = Directory(p.join(root.path, '.shiguang'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  @override
  Future<Directory> documents() => rootDir();

  @override
  Future<Directory> media() => rootDir();

  @override
  Future<Directory> externalRoot() => rootDir();
}

/// 精简版 AppDirs 契约，与手机端 `dirs.dart` 的公开接口保持一致。
///
/// 没有直接复用手机端那份文件，是因为它带着 `ensureDir` 之类只服务于
/// Android 的默认实现；这里保留同名方法，方便两个项目之间对照阅读。
abstract class AppDirs {
  Future<Directory> support();
  Future<Directory> documents();

  Future<Directory> media() async => documents();
  Future<Directory> spool() async => _ensure(await support(), 'incoming');
  Future<Directory> outgoing() async => _ensure(await support(), 'outgoing');
  Future<Directory> externalRoot() => documents();

  Future<File> indexPath() async {
    final base = await support();
    return File(p.join(base.path, 'index.jsonl'));
  }

  Future<Directory> _ensure(Directory parent, String name) async {
    final dir = Directory(p.join(parent.path, name));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }
}
