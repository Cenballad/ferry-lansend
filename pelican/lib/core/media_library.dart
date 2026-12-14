import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

/// 本机相册里的一张照片 / 一段视频。
class MediaItem {
  const MediaItem({
    required this.path,
    required this.name,
    required this.video,
    required this.durationMs,
    required this.date,
    this.thumb = '',
  });

  final String path;
  final String name;
  final bool video;
  final int durationMs;

  /// 秒级时间戳（MediaStore 的 DATE_ADDED）。
  final int date;

  /// 用于显示的图：图片就是自己，视频是原生生成的缩略图。
  /// `Image.file` 解不了 mp4，所以视频必须走这个字段。
  final String thumb;

  /// 实际拿去画的那张图。
  String get preview => thumb.isNotEmpty ? thumb : path;
}

/// 一个相册（MediaStore 的 bucket）。
class MediaAlbum {
  const MediaAlbum({
    required this.id,
    required this.name,
    required this.count,
    required this.cover,
  });

  final String id;
  final String name;
  final int count;

  /// 最新一张的路径，用作封面。可能为空（文件被删但索引还在）。
  final String cover;
}

/// 一次性取回的相册数据。
class MediaBundle {
  const MediaBundle({
    required this.imageAlbums,
    required this.videoAlbums,
    required this.items,
  });

  final List<MediaAlbum> imageAlbums;
  final List<MediaAlbum> videoAlbums;
  final List<MediaItem> items;
}

/// 直接读 MediaStore 的相册数据，对应原生 `com.ember.relay/pick` 通道。
///
/// 为什么不继续用系统选择器：这台 ROM 的相册选择器只显示 3 个相册，
/// 而 MediaStore 里有 16 个（实测），自绘才能把它们都列出来。
class MediaLibrary {
  const MediaLibrary();

  static const MethodChannel _channel = MethodChannel('com.ember.relay/pick');

  Future<bool> hasPermission() async {
    try {
      final r = await _channel
          .invokeMethod<bool>('hasMediaPermission')
          .timeout(const Duration(seconds: 5));
      return r ?? false;
    } on TimeoutException {
      // 兼容层（某些第三方运行环境）可能不响应这个查询，
      // 超时就当没权限，让调用方走不需要权限的兜底路径。
      return false;
    } on Object {
      return false;
    }
  }

  /// 弹系统授权框。用户拒绝返回 false，调用方应当收场。
  ///
  /// **必须有超时**：某些兼容运行时里，授权弹窗可能根本不出现、
  /// 或者出现了但 `onRequestPermissionsResult` 不回调。没有超时的话这个 Future
  /// 永远不完成，界面就一直卡在"选择中"，最后被系统判为无响应。
  Future<bool> requestPermission({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    try {
      final r = await _channel
          .invokeMethod<bool>('requestMediaPermission')
          .timeout(timeout);
      return r ?? false;
    } on TimeoutException {
      return false;
    } on Object {
      return false;
    }
  }

  /// 一次拿全：图片相册 + 视频相册 + 全部媒体项。
  ///
  /// 只发**一次** channel 调用、只算**一个**超时。之前拆成 4 次调用时，
  /// 每一步都要单独等超时，最坏 50 秒，界面一定先被判无响应。
  ///
  /// 返回 null 表示读取失败（超时/异常/运行环境不支持）。
  Future<MediaBundle?> bootstrap({int limit = 2000}) async {
    try {
      final raw = await _channel
          .invokeMethod<String>('bootstrap', {'limit': limit})
          .timeout(const Duration(seconds: 8));
      if (raw == null || raw.isEmpty) return null;

      final map = jsonDecode(raw) as Map<String, Object?>;
      final items = [
        ..._parseItems(map['images']),
        ..._parseItems(map['videos']),
      ]..sort((a, b) => b.date.compareTo(a.date));

      return MediaBundle(
        imageAlbums: _parseAlbums(map['imageAlbums']),
        videoAlbums: _parseAlbums(map['videoAlbums']),
        items: items,
      );
    } on Object {
      return null;
    }
  }

  List<MediaAlbum> _parseAlbums(Object? raw) {
    final list = raw as List<Object?>? ?? const [];
    return [
      for (final e in list)
        if (e is Map)
          MediaAlbum(
            id: (e['id'] as String?) ?? '',
            name: (e['name'] as String?) ?? '未命名',
            count: (e['count'] as num?)?.toInt() ?? 0,
            cover: (e['cover'] as String?) ?? '',
          ),
    ];
  }

  List<MediaItem> _parseItems(Object? raw) {
    final list = raw as List<Object?>? ?? const [];
    return [
      for (final e in list)
        if (e is Map)
          MediaItem(
            path: (e['path'] as String?) ?? '',
            name: (e['name'] as String?) ?? '',
            video: (e['video'] as bool?) ?? false,
            durationMs: (e['duration'] as num?)?.toInt() ?? 0,
            date: (e['date'] as num?)?.toInt() ?? 0,
            thumb: (e['thumb'] as String?) ?? '',
          ),
    ].where((it) => it.path.isNotEmpty).toList();
  }

  Future<List<MediaAlbum>> albums({String type = 'image'}) async {
    // 超时兜底同上：宁可显示空相册，也不能把界面挂死。
    final raw = await _channel
        .invokeMethod<String>('listAlbums', {'type': type})
        .timeout(const Duration(seconds: 10));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final map = jsonDecode(raw) as Map<String, Object?>;
      final list = map['albums'] as List<Object?>? ?? const [];
      return [
        for (final e in list)
          if (e is Map)
            MediaAlbum(
              id: (e['id'] as String?) ?? '',
              name: (e['name'] as String?) ?? '未命名',
              count: (e['count'] as num?)?.toInt() ?? 0,
              cover: (e['cover'] as String?) ?? '',
            ),
      ];
    } on Object {
      return const [];
    }
  }

  /// [albumId] 为空表示「全部照片」。
  Future<List<MediaItem>> items({String? albumId, String type = 'image'}) async {
    final raw = await _channel.invokeMethod<String>('listMedia', {
      'type': type,
      'albumId': albumId,
      'limit': 2000,
    }).timeout(const Duration(seconds: 15));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<Object?>;
      return [
        for (final e in list)
          if (e is Map)
            MediaItem(
              path: (e['path'] as String?) ?? '',
              name: (e['name'] as String?) ?? '',
              video: (e['video'] as bool?) ?? false,
              durationMs: (e['duration'] as num?)?.toInt() ?? 0,
              date: (e['date'] as num?)?.toInt() ?? 0,
              thumb: (e['thumb'] as String?) ?? '',
            ),
      ].where((it) => it.path.isNotEmpty).toList();
    } on Object {
      return const [];
    }
  }
}
