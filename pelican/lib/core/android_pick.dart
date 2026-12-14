import 'dart:convert';

import 'package:flutter/services.dart';

import 'sender.dart' show PickedFile;

/// 安卓的系统相册选择器（Android 13 / API 33 起）。
///
/// 为什么不用 file_picker 选图片：它内部发的是 `ACTION_GET_CONTENT`，落到的
/// 是系统的 DocumentsUI——一个按目录组织的文件浏览器，没有相册时间线，用户在
/// 一堆文件夹里翻图很难受。这里改接 `MediaStore.ACTION_PICK_IMAGES`：
/// 相册式网格、按时间排、自带多选，而且**不需要任何权限**（系统只授权被选中的项）。
///
/// 低于 Android 13 的设备没有这个选择器，调用方需要回退到原来的实现。
///
/// 原生侧（MainActivity）会把选中的项复制进应用缓存再返回路径，原因和系统选择器一致：
/// 选择器给的授权是临时的，传输过程中可能失效。
class AndroidPicker {
  const AndroidPicker();

  static const MethodChannel _channel = MethodChannel('com.ember.relay/pick');

  /// 当前设备有没有系统相册选择器。
  Future<bool> get isAvailable async {
    try {
      return await _channel.invokeMethod<bool>('isPhotoPickerAvailable') ?? false;
    } on Object {
      return false;
    }
  }

  /// 打开相册选择器挑图片和视频。
  ///
  /// [max] 是一次最多能选几项（系统上限由 `getPickImagesMaxLimit()` 决定，通常 100）。
  ///
  /// 返回 null 表示这台设备不支持（低于 Android 13），调用方应当回退。
  /// 用户取消时返回空列表。
  Future<List<PickedFile>?> pickMedia({int max = 30}) async {
    String? raw;
    try {
      raw = await _channel.invokeMethod<String>('pickMedia', {'max': max});
    } on PlatformException catch (e) {
      if (e.code == 'not_supported') return null;
      rethrow;
    } on MissingPluginException {
      return null;
    }

    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<Object?>;
      final picked = <PickedFile>[];
      for (final item in list) {
        if (item is! Map) continue;
        final map = item.cast<String, Object?>();
        final path = map['path'] as String?;
        if (path == null || path.isEmpty) continue;
        // 名字必须跟着路径一起回来：缓存里的文件名可能为防撞名被改过。
        picked.add(PickedFile(path, name: map['name'] as String?));
      }
      return picked;
    } on Object {
      return const [];
    }
  }

  /// 探针：统计本机能看到的相册。
  ///
  /// 只用来验证"自绘选择器能不能显示全部相册"这个前提，不参与正常流程。
  /// [type] 传 `image` 或 `video`。
  Future<Map<String, Object?>?> listAlbums({String type = 'image'}) async {
    try {
      final raw = await _channel.invokeMethod<String>('listAlbums', {'type': type});
      if (raw == null || raw.isEmpty) return null;
      return jsonDecode(raw) as Map<String, Object?>;
    } on Object {
      return null;
    }
  }
}
