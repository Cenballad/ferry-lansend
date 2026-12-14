import 'package:flutter/material.dart';

import '../core/protocol.dart';

/// 按文件大类给出图标。整个 App 只有这一处定义，避免各处各写一套。
IconData iconForKind(FileKind kind) {
  switch (kind) {
    case FileKind.image:
      return Icons.image_rounded;
    case FileKind.video:
      return Icons.videocam_rounded;
    case FileKind.audio:
      return Icons.audiotrack_rounded;
    case FileKind.document:
      return Icons.description_rounded;
    case FileKind.archive:
      return Icons.folder_zip_rounded;
    case FileKind.apk:
      return Icons.android_rounded;
    case FileKind.other:
      return Icons.insert_drive_file_rounded;
  }
}

/// 类型的中文名，用于列表里的副标题。
String labelForKind(FileKind kind) {
  switch (kind) {
    case FileKind.image:
      return '图片';
    case FileKind.video:
      return '视频';
    case FileKind.audio:
      return '音频';
    case FileKind.document:
      return '文档';
    case FileKind.archive:
      return '压缩包';
    case FileKind.apk:
      return '安装包';
    case FileKind.other:
      return '文件';
  }
}

/// 扩展名，大写显示。没有扩展名时返回空串。
String extLabel(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot < 0 || dot == fileName.length - 1) return '';
  final ext = fileName.substring(dot + 1).toUpperCase();
  return ext.length <= 5 ? ext : '';
}
